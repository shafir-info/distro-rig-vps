#!/usr/bin/env bash
# Record the demo inside a throwaway rig-in-a-VM, so the capture carries no trace of any real
# operator identity -- clean by construction rather than by remembering to scope each command.
#
# Publication recording -- a fresh work directory is mandatory:
#     work=$(mktemp -d) && DRVPS_NESTED_WORK="$work" media/record-demo-nested.sh
#
# The default (or any existing) work directory resumes: it reuses that L1, skips the install if
# one is present, and skips the golden build if a matching distro is registered -- none of which
# is checked against the current tree. Reuse is for debugging a failed run, never for publishing.
#
# This is what produced the shipped media/demo.cast. It needs an OUTER rig to host the L1:
# an unprivileged drvpsctl account, a ubuntu26 golden, and nested KVM on the outer host.
#
# Three mechanisms are load-bearing: chunked transfer stays below the rigctl push cap; the inner
# bridge is renumbered so it cannot collide with the outer rig's; and the installer and golden
# build run detached because both exceed the synchronous per-exec limit.
#
# The L1 is created with a TTL so the reaper always reclaims it. It is deliberately NOT
# destroyed on failure -- a failed stage is worth inspecting -- and its id is written to
# $IDFILE so cleanup is always possible.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RC=/opt/distro-rig-vps/bin/rigctl
WORK="${DRVPS_NESTED_WORK:-${TMPDIR:-/tmp}/drvps-nested}"
IDFILE="$WORK/l1.id"
L1_DISTRO=ubuntu26          # 12GB golden: room for the inner golden + an L2 overlay
INNER_DISTRO=fedora44       # what the demo itself boots; keeps record-demo.sh unchanged
INNER_BRIDGE_IP=10.199.0.1
MEMBER=agent                # neutral name: this is what appears on screen
CHUNK=200000                # stay under the 256 KiB rigctl push cap (DR_VPS_TRANSFER_MAX_BYTES)

mkdir -p "$WORK"
say()  { echo "[$(date -u +%H:%M:%S)] == $* =="; }
fail() { echo "NESTED-BUILD FAIL: $*" >&2; exit 1; }
_st()  { jq -r '.status // "?"' <<<"$1"; }
_out() { jq -r '.stdout // ""' <<<"$1"; }

ID="$(cat "$IDFILE" 2>/dev/null || true)"

rexec() {  # run as root inside the L1; fails loudly
  local r; r=$(RIGCTL_TIMEOUT=280 timeout 300 "$RC" exec "$ID" "$1" 2>&1) || fail "exec transport"
  [ "$(_st "$r")" = ok ] || { echo "$r" | jq -r '.stderr // .reason // .status' >&2; fail "exec failed"; }
  _out "$r"
}

# run a LONG command detached and poll it; $2 = minutes ceiling, $3 = label
rlong() {
  local job state miss=0 i ceil="$2"
  job=$(RIGCTL_TIMEOUT=120 timeout 140 "$RC" exec-detach "$ID" "$1" 2>&1 | jq -r '.stdout' | tr -d '[:space:]')
  [ -n "$job" ] || fail "$3: exec-detach returned no job"
  echo "  job=$job ($3, ceiling ${ceil}m)"
  for i in $(seq 1 $(( ceil * 2 ))); do
    state=$(RIGCTL_TIMEOUT=60 timeout 80 "$RC" exec-status "$job" 2>/dev/null | jq -r '.stdout' | tr -d '\n')
    case "$state" in
      *running*) miss=0; [ $(( i % 4 )) -eq 0 ] && echo "  [$(date -u +%H:%M:%S)] $3 still running"; sleep 30 ;;
      "")        miss=$(( miss + 1 )); echo "  [$(date -u +%H:%M:%S)] watcher unresponsive ${miss}/6"
                 [ "$miss" -ge 6 ] && fail "$3: watcher unresponsive ~3min"; sleep 30 ;;
      *)         echo "  $3: $state"
                 case "$state" in *rc=0*|*done*0*) return 0 ;; esac
                 RIGCTL_TIMEOUT=90 timeout 110 "$RC" exec-errors "$job" 2>/dev/null | jq -r '.stdout // ""' | tail -25
                 fail "$3 failed (state=$state)" ;;
    esac
  done
  fail "$3: exceeded ${ceil}m ceiling"
}

# ---------------------------------------------------------------- stage 1: the L1
if [ -z "$ID" ]; then
  say "stage 1: create L1 ($L1_DISTRO, 4h ttl, 8G, 4cpu)"
  res=$(RIGCTL_TIMEOUT=900 timeout 920 "$RC" create demorig "$L1_DISTRO" 4 8192 4 2>&1) || fail "L1 create transport"
  [ "$(_st "$res")" = ok ] || { echo "$res" >&2; fail "L1 create refused"; }
  ID=$(_out "$res" | tr -d '[:space:]'); [ -n "$ID" ] || fail "no L1 id"
  printf '%s' "$ID" > "$IDFILE"
  echo "  L1 = $ID (recorded in $IDFILE)"
  RIGCTL_TIMEOUT=420 timeout 440 "$RC" wait "$ID" >/dev/null 2>&1 || true
  for _ in $(seq 1 30); do
    RIGCTL_TIMEOUT=30 timeout 45 "$RC" exec "$ID" 'echo READY' 2>/dev/null | jq -e '.status=="ok"' >/dev/null 2>&1 && break
    sleep 10
  done
else
  say "stage 1: reusing L1 $ID"
fi
# shellcheck disable=SC2016  # guest-side literal: must not expand locally
rexec 'echo "l1: $(id -un)@$(hostname) kvm=$(test -e /dev/kvm && echo present || echo ABSENT)"'
rexec 'test -e /dev/kvm' >/dev/null || fail "no nested /dev/kvm in the L1"

# ---------------------------------------------------------------- stage 2: install drvps inside
if ! rexec 'test -x /opt/distro-rig-vps/bin/dr-vps && echo yes || echo no' | grep -q yes; then
  say "stage 2a: pack + chunked push of the runtime tree"
  rm -f "$WORK"/chunk.* "$WORK/slim.tar.gz"
  tar czf "$WORK/slim.tar.gz" -C "$ROOT" --exclude='.git' --exclude='tests' --exclude='handout' \
      --exclude='media' --exclude='__pycache__' --exclude='*.pyc' \
      bin src etc share tools VERSION LICENSE || fail "pack"
  split -b "$CHUNK" "$WORK/slim.tar.gz" "$WORK/chunk."
  # shellcheck disable=SC2012  # chunk names are generated by split(1); no odd chars
  n=$(ls -1 "$WORK"/chunk.* | wc -l); echo "  $n chunks"
  for c in "$WORK"/chunk.*; do
    s=$(RIGCTL_TIMEOUT=120 timeout 140 "$RC" push "$ID" "$c" "/tmp/drvps.part.${c##*.}" 2>&1)
    [ "$(_st "$s")" = ok ] || fail "push ${c##*.}"
  done
  rexec 'set -e
    cat /tmp/drvps.part.* > /tmp/drvps.tar.gz
    mkdir -p /opt/distro-rig-vps && tar xzf /tmp/drvps.tar.gz -C /opt/distro-rig-vps
    chown -R root:root /opt/distro-rig-vps
    sed -i "s|10\.123\.0\.1/32|'"$INNER_BRIDGE_IP"'/32|" /opt/distro-rig-vps/etc/fleet.json
    grep -q "'"$INNER_BRIDGE_IP"'/32" /opt/distro-rig-vps/etc/fleet.json' >/dev/null || fail "stage/renumber"
  say "stage 2b: dr-vps-setup inside the L1 (detached)"
  rlong 'cd /opt/distro-rig-vps && DR_VPS_BRIDGE_IP='"$INNER_BRIDGE_IP"' ./bin/dr-vps-setup --yes --force-squid' 25 'installer'
else
  say "stage 2: drvps already installed in the L1"
fi
rexec 'systemctl is-active --quiet libvirtd && echo LIBVIRTD_OK' | grep -q LIBVIRTD_OK || fail "libvirtd inactive"
echo "  libvirtd active"

say "stage 2c: scope this small L1 (capacity + bake floor) and unblock supermin"
# shellcheck disable=SC2016  # guest-side literal: must not expand locally
rexec 'set -e
  # The defaults are sized for a real host: an 8G L1 fails the RAM reserve, and the 10 GiB bake
  # floor cannot be met on an 11G root. Safe only for a throwaway L1 -- never carry these to a
  # real host.
  grep -q DR_VPS_HOST_RESERVE_MB /etc/distro-rig-vps/env || cat >> /etc/distro-rig-vps/env <<EOF
: "\${DR_VPS_HOST_RESERVE_MB:=512}"
: "\${DR_VPS_DEFAULT_MEM_MB:=1024}"
: "\${DR_VPS_MIN_DISK_MB:=1024}"
: "\${DR_VPS_MIN_FREE_MB:=4096}"
EOF
  # Ubuntu ships the kernel 0600, so the non-root build user cannot read it and supermin cannot
  # build the libguestfs appliance (the bake error names this as cause 1).
  chmod 0644 /boot/vmlinuz-*
  systemctl restart drvps-rigctl; sleep 2
  systemctl is-active drvps-rigctl' >/dev/null || fail "L1 scoping"
echo "  capacity scoped, kernel readable, watcher restarted"

# ---------------------------------------------------------------- stage 3: inner golden
if ! rexec 'runuser -u drvps -- /opt/distro-rig-vps/bin/dr-vps distros 2>/dev/null | grep -c '"$INNER_DISTRO"' || true' | grep -qE '^[1-9]'; then
  say "stage 3: build the inner $INNER_DISTRO golden (detached; fetches through the outer cache)"
  # NOTE: no line continuation inside single quotes -- a backslash-newline there is LITERAL, so
  # it corrupts the command silently.
  # `runuser` leaks root's XDG_RUNTIME_DIR=/run/user/0, which drvps cannot write, so libguestfs
  # fails to make its temp dir. The documented operator form is `sudo -u drvps -H`; this is the
  # equivalent: drop XDG_RUNTIME_DIR and give drvps a real HOME and TMPDIR.
  # The stock recipe lists packages, whose bake needs appliance egress -- which a fenced L1 cannot
  # provide (STATUS.md defers "bake-through-cache"). dr_vps_image.sh takes a --no-network CA-only
  # path when packages is empty, and the cache-CA injection we DO need is independent of packages.
  rexec 'jq "(.packages)=[]" /opt/distro-rig-vps/etc/recipes/'"$INNER_DISTRO"'.json > /opt/distro-rig-vps/etc/recipes/'"$INNER_DISTRO"'-ca.json' >/dev/null
  rlong 'runuser -u drvps -- env -u XDG_RUNTIME_DIR HOME=/home/drvps TMPDIR=/var/lib/distro-rig-vps/tmp /opt/distro-rig-vps/bin/dr-vps build /opt/distro-rig-vps/etc/recipes/'"$INNER_DISTRO"'-ca.json' 45 'golden build'
else
  say "stage 3: inner golden already present"
fi
rexec 'runuser -u drvps -- /opt/distro-rig-vps/bin/dr-vps distros'

# ---------------------------------------------------------------- stage 4: clean member + tools
say "stage 4: neutral member '$MEMBER' + recorder tooling"
# shellcheck disable=SC2016  # guest-side literal: must not expand locally
rexec 'set -e
  id -u '"$MEMBER"' >/dev/null 2>&1 || useradd -m -s /bin/bash '"$MEMBER"'
  # drvpsvc is the operator-created service-plane group (DR_VPS_SERVICE_GROUP); the installer does
  # not create it. Creating it mirrors an operator enabling the service plane.
  getent group drvpsvc >/dev/null || groupadd drvpsvc
  usermod -aG drvpsctl,drvpsvc '"$MEMBER"'
  command -v asciinema >/dev/null || { apt-get update -qq && apt-get install -y -qq asciinema jq; }
  command -v asciinema >/dev/null && command -v jq >/dev/null && echo TOOLS_OK' | grep -q TOOLS_OK \
  || fail "member/tooling setup"
# Ask the sudo policy directly rather than inferring it from a refusal message. `sudo -n true`
# failing cannot distinguish "no sudoers entry" from password-gated or command-specific policy,
# so a publication recording must be gated on the policy itself. Indeterminate output aborts:
# for this gate, "cannot tell" is not "none".
say "stage 4b: confirm $MEMBER has no sudo policy (authoritative, root-side)"
POL=$(rexec "LC_ALL=C sudo -l -U $MEMBER 2>&1 || true")
case "$POL" in
  *"not allowed to run sudo"*|*"no sudoers entry"*)
      echo "  sudo policy for $MEMBER: none" ;;
  *"may run the following commands"*|*"NOPASSWD"*)
      fail "$MEMBER has a sudo policy -- a publication recording must not be made by a sudo-capable account" ;;
  *)  fail "could not determine $MEMBER's sudo policy; refusing to record. sudo said: $(printf '%s' "$POL" | head -1)" ;;
esac

DEMO64=$(base64 -w0 < "$ROOT/media/record-demo.sh")
rexec "printf '%s' '$DEMO64' | base64 -d > /home/$MEMBER/record-demo.sh
  chmod 0755 /home/$MEMBER/record-demo.sh && chown $MEMBER:$MEMBER /home/$MEMBER/record-demo.sh && echo DEMO_STAGED" \
  | grep -q DEMO_STAGED || fail "stage record-demo.sh"
rexec "runuser -u $MEMBER -- id -nG"

# ---------------------------------------------------------------- stage 5: record + pull
say "stage 5: record the demo inside the L1, as $MEMBER"
# asciinema 2.x has no --window-size; geometry is --cols/--rows. Relative paths from the member's
# home so the cast header records "bash record-demo.sh", never an absolute path with a username.
# shellcheck disable=SC2016  # guest-side literal: must not expand locally
rlong 'runuser -u '"$MEMBER"' -- sh -c "cd /home/'"$MEMBER"' && TERM=xterm-256color asciinema rec -i 2 --overwrite --cols 100 --rows 30 -t \"distro-rig-vps: root for the agent, not the host\" -c \"bash record-demo.sh\" demo.cast"' 20 'recording'

say "stage 6: pull the cast out"
RIGCTL_TIMEOUT=180 timeout 200 "$RC" pull "$ID" "/home/$MEMBER/demo.cast" > "$WORK/demo-nested.cast" 2>/dev/null
[ -s "$WORK/demo-nested.cast" ] || fail "pull produced no cast"
echo "  pulled $(stat -c%s "$WORK/demo-nested.cast") bytes -> $WORK/demo-nested.cast"

say "stage 7: gate it"
python3 "$ROOT/media/verify-cast.py" "$WORK/demo-nested.cast" || fail "the nested cast did not pass verify-cast.py"

echo
say "NESTED RECORDING COMPLETE -- $WORK/demo-nested.cast"
echo "  it is NOT installed automatically: a resumed run can produce a valid but stale cast."
echo "  to publish it:"
echo "      install -m 0644 $WORK/demo-nested.cast media/demo.cast && media/make-media.sh"
echo "  L1 $ID left running for inspection; destroy it when done (TTL reaper is the backstop)"
