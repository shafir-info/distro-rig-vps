#!/usr/bin/env bash
# Update an installed distro-rig-vps to a git ref, from the canonical repository.
#
#     sudo /opt/distro-rig-vps/tools/drvps-update.sh            # default ref (master)
#     sudo /opt/distro-rig-vps/tools/drvps-update.sh v0.3.0-beta.2
#     sudo /opt/distro-rig-vps/tools/drvps-update.sh --dry-run master
#
# Implements docs/UPDATE-RUNBOOK.md. State (store DB, pool, overlays, snapshots,
# goldens) lives under /var/lib/distro-rig-vps and is NEVER touched: this swaps the
# code tree under /opt only. That is the difference between this and
# `dr-vps-setup --uninstall`, which does remove state.
#
# Clones fresh from the public repository rather than from a user-owned checkout,
# because root must not execute a tree an unprivileged account can write -- the same
# reason dr-vps-setup refuses to run from one.
#
# Paths and the source URL are FIXED constants, not env or argv: a privileged script
# must not take a path-or-command door. The only argument is a git ref, charset-checked.
set -euo pipefail

readonly REPO_URL="https://github.com/shafir-info/distro-rig-vps.git"
readonly PREFIX="/opt/distro-rig-vps"
readonly BACKUP_DIR="/root/drvps-backups"
readonly STATE_DIR="/var/lib/distro-rig-vps"
readonly UNITS=(drvps-rigctl.service drvps-rigsubmit.socket)

DRY_RUN=0
REF="master"
for a in "$@"; do
  case "$a" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    -*) echo "unknown option: $a" >&2; exit 2 ;;
    *)  REF="$a" ;;
  esac
done

# A ref reaches git as data, but keep it to a conservative charset so nothing can be
# read as an option or a path traversal.
case "$REF" in
  ''|-*|*..*) echo "refusing suspicious ref: $REF" >&2; exit 2 ;;
esac
case "$REF" in
  *[!A-Za-z0-9._/-]*) echo "ref has unexpected characters: $REF" >&2; exit 2 ;;
esac

say()  { printf '\n== %s ==\n' "$*"; }
run()  { if [ "$DRY_RUN" -eq 1 ]; then printf '  [dry-run] %s\n' "$*"; else "$@"; fi; }
die()  { printf 'drvps-update: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "must run as root (use sudo)"
[ -d "$PREFIX" ]     || die "$PREFIX does not exist -- this updates an EXISTING install; use dr-vps-setup for a first install"
command -v git     >/dev/null || die "git is required"
command -v rsync   >/dev/null || die "rsync is required"

# This script lives inside the tree it is about to replace. rsync --delete would swap
# the file out from under bash, which reads scripts incrementally. Re-exec from a copy.
if [ "${DRVPS_UPDATE_REEXEC:-}" != 1 ]; then
  self_copy=$(mktemp /tmp/drvps-update.XXXXXX.sh) || die "mktemp failed"
  cat "$0" > "$self_copy"
  chmod 0700 "$self_copy"
  DRVPS_UPDATE_REEXEC=1 exec "$self_copy" "$@"
fi
# From here the running file is the temp copy; remove it when we exit.
trap 'rm -f "$0"' EXIT

WORK=""
cleanup_work() { [ -n "$WORK" ] && [ -d "$WORK" ] && rm -rf -- "$WORK"; return 0; }
trap 'cleanup_work; rm -f "$0"' EXIT

say "current install"
"$PREFIX/bin/dr-vps" version 2>/dev/null | sed 's/^/  /' || echo "  (version unavailable)"

say "fetch $REF from $REPO_URL"
WORK=$(mktemp -d /root/.drvps-update.XXXXXX) || die "mktemp -d failed"
chmod 0700 "$WORK"
if [ "$DRY_RUN" -eq 1 ]; then
  printf '  [dry-run] git clone --depth 1 --branch %s %s\n' "$REF" "$REPO_URL"
else
  git clone --quiet --depth 1 --branch "$REF" "$REPO_URL" "$WORK/src" \
    || die "clone failed -- is '$REF' a valid branch or tag?"
fi

if [ "$DRY_RUN" -eq 0 ]; then
  # Guard BEFORE any destructive step: a malformed tree must never reach rsync --delete.
  [ -x "$WORK/src/bin/dr-vps-setup" ] || die "fetched tree has no executable bin/dr-vps-setup -- refusing"
  [ -d "$WORK/src/src" ] && [ -d "$WORK/src/etc" ] || die "fetched tree is missing src/ or etc/ -- refusing"
  new_ver=$(cat "$WORK/src/VERSION" 2>/dev/null || echo "?")
  new_sha=$(git -C "$WORK/src" rev-parse --short HEAD)
  echo "  fetched $REF -> $new_sha (VERSION $new_ver)"
  rm -rf -- "$WORK/src/.git"          # never install a .git into /opt
fi

say "back up the current tree and the store DB"
TS=$(date -u +%Y%m%dT%H%M%SZ)
run install -d -m 0700 "$BACKUP_DIR"
run tar -C /opt -czf "$BACKUP_DIR/opt-$TS.tar.gz" distro-rig-vps
if [ -f "$STATE_DIR/store.db" ]; then
  run cp -a "$STATE_DIR/store.db" "$BACKUP_DIR/store.db-$TS"
else
  echo "  note: $STATE_DIR/store.db not found; the DB backup is a safety net, not a dependency"
fi
[ "$DRY_RUN" -eq 1 ] || find "$BACKUP_DIR" -maxdepth 1 -type f -printf '  %f  %s bytes\n' | sort

say "stop the watcher (running VMs are libvirt domains and keep running)"
run systemctl stop "${UNITS[@]}"

say "swap the code"
run rsync -a --delete "$WORK/src/" "$PREFIX/"
run chown -R root:drvpsctl "$PREFIX"
run chmod -R u=rwX,g=rX,o= "$PREFIX"     # git preserves only the exec bit; drop the world bit
run chmod 0750 "$PREFIX"                 # drvps must traverse the top dir
if command -v restorecon >/dev/null 2>&1; then
  # Mandatory on SELinux hosts: a wrong label makes the confined watcher fail 203/EXEC.
  run restorecon -RF "$PREFIX"
fi

say "re-run the idempotent installer (provisions new host config; does NOT rebuild goldens)"
run "$PREFIX/bin/dr-vps-setup" --yes

say "restart"
run systemctl start "${UNITS[@]}"
if [ "$DRY_RUN" -eq 0 ]; then
  sleep 2
  for u in "${UNITS[@]}"; do printf '  %-32s %s\n' "$u" "$(systemctl is-active "$u" 2>&1)"; done
fi

say "verify"
if [ "$DRY_RUN" -eq 1 ]; then
  echo "  [dry-run] nothing was changed"
else
  "$PREFIX/bin/dr-vps" version 2>/dev/null | sed 's/^/  /' || echo "  (version unavailable)"
  echo "  goldens still registered:"
  runuser -u drvps -- "$PREFIX/bin/dr-vps" distros 2>/dev/null | sed 's/^/    /' || echo "    (could not list -- check dr-vps doctor)"
  echo
  echo "  rollback if needed:"
  echo "    sudo systemctl stop ${UNITS[*]}"
  echo "    sudo rm -rf $PREFIX && sudo mkdir -p $PREFIX"
  echo "    sudo tar -C /opt -xzf $BACKUP_DIR/opt-$TS.tar.gz"
  echo "    sudo systemctl start ${UNITS[*]}"
fi
