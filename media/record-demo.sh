#!/bin/bash
# Records the distro-rig-vps proof loop against a REAL rig, for asciinema to capture.
#
#   asciinema rec -i 2 --overwrite --window-size 100x30 \
#     -c "bash media/record-demo.sh" media/demo.cast
#
# Run it from the repository root with relative paths: asciinema stores the invocation string
# verbatim in the cast header, so an absolute path would publish the recorder's home directory.
#
# SCOPE. This is the short, human-facing hook, not a compliance matrix. What it demonstrates:
# root inside a disposable guest, while the host account is outside wheel/sudo/kvm/libvirt, cannot
# read /dev/kvm, and cannot use sudo non-interactively. What it does NOT establish: the absence of
# password-gated or command-specific sudo policy -- `sudo -n true` failing does not exclude either.
# Do not describe this beat as proof of "no sudo". It deliberately leaves the package-cache and
# egress-allowlist story to the README. Two consequences:
#   * every step here works WITHOUT a reachable package mirror, so the loop also records inside a
#     nested rig, where the inner cache has no upstream parent;
#   * the systemd proof authors a unit instead of installing one, so it exercises real service
#     management without depending on a reachable mirror. A container can also run systemd as
#     PID 1; what it cannot do is boot its own kernel, which the preceding beat shows.
#
# This is a PRESENTATION RECORDER, not an acceptance gate: it does not use errexit, so a step can
# fail without aborting the run. Always gate the result with media/verify-cast.py before rendering.
#
# Requirements: an unprivileged account in the drvpsctl group, a registered fedora44 golden, and a
# healthy rig. No sudo and no /dev/kvm -- that is the point.
#
# It creates ONE throwaway VM with a 1h TTL and attempts to destroy it on completion. Cleanup is
# best-effort; the TTL reaper is the backstop.
#
# The damage step targets Fedora's real rpm database at /usr/lib/sysimage/rpm -- dnf5 survives
# removal of the legacy /var/lib/rpm -- plus the dnf and systemctl binaries, so the command that
# follows it can actually demonstrate the breakage.
set -uo pipefail

RIGCTL=${RIGCTL:-/opt/distro-rig-vps/bin/rigctl}
VMNAME="demo$(date -u +%H%M%S)"
VMID=""

C_HDR=$'\033[1;38;5;39m'; C_CMD=$'\033[38;5;35m'; C_OK=$'\033[1;38;5;40m'
C_BAD=$'\033[1;38;5;203m'; C_DIM=$'\033[38;5;245m'; C_OFF=$'\033[0m'

say()  { printf '\n%s== %s%s\n' "$C_HDR" "$*" "$C_OFF"; sleep 0.4; }
note() { printf '%s   %s%s\n' "$C_DIM" "$*" "$C_OFF"; sleep 0.2; }
cmd()  { printf '%s$%s %s\n' "$C_CMD" "$C_OFF" "$*"; sleep 0.25; }

# Run a rigctl verb and unwrap the JSON envelope to its stdout. Guest commands are echoed QUOTED
# (they are one argument), and the long VM id is shown as the shell var that holds it.
rg() {
  case "$1" in
    exec|exec-detach) cmd "rigctl $1 \"\$vm\" '$3'" ;;
    *) cmd "rigctl $1${2:+ \"\$vm\"}${3:+ $3}" ;;
  esac
  local _env _rc
  _env=$("$RIGCTL" "$@")
  printf '%s\n' "$_env" | jq -r 'if .exit_code==0 then (.stdout|rtrimstr("\n")) else "exit \(.exit_code)  \(.stderr)" end'
  # Return the ENVELOPE's exit code, not jq's: `rg destroy "$vm" && VMID=""` must not stop
  # tracking the VM when the verb itself failed, or the EXIT trap skips cleanup.
  _rc=$(printf '%s' "$_env" | jq -r '.exit_code // 1' 2>/dev/null)
  case "$_rc" in ''|*[!0-9]*) _rc=1 ;; esac
  return "$_rc"
}

cleanup() {
  [ -n "$VMID" ] || return 0
  printf '\n%s   cleaning up: destroying %s%s\n' "$C_DIM" "$VMID" "$C_OFF"
  "$RIGCTL" destroy "$VMID" >/dev/null 2>&1
}
trap cleanup EXIT

# ---------------------------------------------------------------- 1. the host boundary
say "The account driving this rig has no hypervisor privilege"
# Probe the groups that MATTER instead of dumping `id -nG`: the raw list also names unrelated
# groups from whatever else the account does, which should not be published in a demo.
# shellcheck disable=SC2016  # display literal: $g must render unexpanded on screen
cmd 'for g in wheel sudo kvm libvirt; do id -nG | tr " " "\n" | grep -qx $g && echo "IN $g" || echo "not in $g"; done'
for g in wheel sudo kvm libvirt; do id -nG | tr ' ' '\n' | grep -qx "$g" && echo "IN $g" || echo "not in $g"; done
cmd 'sudo -n true'
if ! command -v sudo >/dev/null 2>&1; then printf '%ssudo: not installed%s\n' "$C_OK" "$C_OFF"
elif sudo -n true 2>/dev/null; then printf '%sHOST SUDO AVAILABLE%s\n' "$C_BAD" "$C_OFF"
else sudo -n true 2>&1 | head -1; fi   # sudo's own words: "not in the sudoers file" and
                                       # "a password is required" are different facts, and a
                                       # canned label would flatten them into an overclaim.
cmd 'ls -l /dev/kvm'
ls -l /dev/kvm
test -r /dev/kvm && printf '%s/dev/kvm IS readable%s\n' "$C_BAD" "$C_OFF" \
                 || printf '%s/dev/kvm: not readable by this user%s\n' "$C_OK" "$C_OFF"
sleep 1.2

# ---------------------------------------------------------------- 2. create
say "One socket request creates a real, disposable VM"
cmd "vm=\$(rigctl create $VMNAME fedora44 1 | jq -r '.stdout' | tr -d '[:space:]')"
VMID=$("$RIGCTL" create "$VMNAME" fedora44 1 | jq -r '.stdout' | tr -d '[:space:]')
[ -n "$VMID" ] || { printf '%screate failed -- aborting%s\n' "$C_BAD" "$C_OFF"; exit 1; }
vm="$VMID"; printf '%s\n' "$vm"
"$RIGCTL" wait "$vm" >/dev/null
sleep 0.8

# ---------------------------------------------------------------- 3. root in a real distro
say "Inside it: uid 0 on a real, systemd-booted Fedora"
rg exec "$vm" 'id -u; grep -o "Fedora Linux [0-9]*" /etc/os-release | head -1; uname -r'
sleep 0.8

# ---------------------------------------------------------------- 4. real PID 1
say "Real PID 1 -- author a unit and systemd runs it"
rg exec "$vm" 'printf "[Unit]\nDescription=drvps demo\n[Service]\nExecStart=/bin/sleep infinity\n" > /etc/systemd/system/demo.service; systemctl daemon-reload; systemctl enable --now demo >/dev/null 2>&1; systemctl is-active demo'
note "A unit written by hand, started by the guest's own PID 1 -- on its own kernel."
sleep 1.0

# ---------------------------------------------------------------- 5. the fence
say "It has no route to the internet"
rg exec "$vm" 'curl -s --max-time 5 https://example.com >/dev/null && echo "REACHED THE INTERNET" || echo "BLOCKED (deny-by-default)"'
sleep 1.0

# ---------------------------------------------------------------- 6. destroy the OS
say "Now wreck it -- root here can do real damage"
rg exec "$vm" 'touch /BROKEN_BY_AGENT && rm -f /usr/bin/dnf /usr/bin/dnf5 /usr/bin/systemctl && rm -rf /usr/lib/sysimage/rpm && test ! -e /usr/lib/sysimage/rpm && test ! -e /usr/bin/systemctl && echo "rpm database and package tooling deleted"'
rg exec "$vm" 'dnf --version >/dev/null 2>&1 && echo "dnf works" || echo "dnf: BROKEN"; systemctl --version >/dev/null 2>&1 && echo "systemctl works" || echo "systemctl: BROKEN"'
sleep 1.2

# ---------------------------------------------------------------- 7. reset
say "Recreate -- re-clone the same pinned golden"
rg recreate "$vm"
"$RIGCTL" wait "$vm" >/dev/null
rg exec "$vm" 'test ! -e /BROKEN_BY_AGENT && echo "marker: GONE"; dnf --version >/dev/null 2>&1 && echo "dnf: back"; systemctl --version >/dev/null 2>&1 && echo "systemctl: back"'
note "Not a repair -- a fresh copy-on-write clone of the pinned base."
sleep 1.0

# ---------------------------------------------------------------- 8. done
say "Destroy it. The account is still outside wheel, sudo, kvm and libvirt."
rg destroy "$vm" && VMID=""      # only stop tracking it if the destroy verb actually succeeded
# shellcheck disable=SC2016  # display literal
cmd 'for g in wheel sudo kvm libvirt; do id -nG | tr " " "\n" | grep -qx $g && echo "IN $g" || echo "not in $g"; done'
for g in wheel sudo kvm libvirt; do id -nG | tr ' ' '\n' | grep -qx "$g" && echo "IN $g" || echo "not in $g"; done
printf '\n%s   Let the agent break the VM. Not the host.%s\n\n' "$C_HDR" "$C_OFF"
sleep 2
