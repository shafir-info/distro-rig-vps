#!/usr/bin/env bats
# Drift + hygiene guard for the agent domain pack (share/agent-context/drvps): orientation that
# persistent-memory agents load on "use drvps". It must stay CURRENT operational truth and must not
# instruct anything an agent cannot do from its seat.
#   forward verb check -- every `rigctl <verb>` inside DOMAIN.md's fenced blocks is a real bin/rigctl
#                         case label AND in the watcher's allowlist. Forward only: the pack is
#                         deliberately partial; docs/AGENT-GUIDE.md is the complete surface and
#                         tests/agent-guide.bats guards that one both ways (its guide currently has
#                         no embedded rigctl forms, so its first-token extractor suffices there).
#   hygiene            -- no sudo/su/doas/virsh/qemu or /dev/kvm as an agent instruction; no private
#                         environment (home paths, personal notes) in a public pack; the create
#                         examples read the VM id from the result envelope, not the raw envelope.
load helpers

_root() { cd "$DR_VPS_SRC/.." && pwd; }
PACK="share/agent-context/drvps"

_rigctl_labels() {  # <rigctl-file>: main-dispatch case labels, alternations split
  grep -oE '^[[:space:]]+[a-z][a-z0-9_|-]*\)' "$1" | sed -E 's/[[:space:]]//g; s/\)//' | tr '|' '\n' | LC_ALL=C sort -u
}
_watcher_allow() {  # <watcher-file>: GLOBAL_VERBS set elements UNION VM_VERBS dict keys, via AST
  python3 - "$1" <<'PY'
import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
verbs = set()
for n in ast.walk(tree):
    if isinstance(n, ast.Assign):
        for t in n.targets:
            if isinstance(t, ast.Name) and t.id in ("GLOBAL_VERBS", "VM_VERBS"):
                v = n.value
                if isinstance(v, ast.Set):
                    verbs |= {e.value for e in v.elts if isinstance(e, ast.Constant)}
                elif isinstance(v, ast.Dict):
                    verbs |= {k.value for k in v.keys if isinstance(k, ast.Constant)}
print("\n".join(sorted(verbs)))
PY
}
_fenced() {  # <file>: the lines inside ``` fences (fence marker from octal backticks)
  local fence; fence=$(printf '\140\140\140')
  awk -v F="$fence" 'index($0,F)==1{f=!f;next} f{print}' "$1"
}
# every `rigctl <verb>` inside fenced lines, EMBEDDED ones included (vmid=$(rigctl create ...)) --
# a first-token-only extractor would let an invalid verb hide inside a command substitution
_doc_verbs() {
  _fenced "$1" | grep -oE '(^|[^A-Za-z0-9_./-])rigctl[[:space:]]+[a-z][a-z0-9-]*' \
    | sed -E 's/^.*rigctl[[:space:]]+//' | LC_ALL=C sort -u
}
_forward_check() {  # <labels> <allow> <verbs>: one tagged line per drift; returns 1 on any
  local labels="$1" allow="$2" verbs="$3" v bad=0
  for v in $verbs; do
    printf '%s\n' "$labels" | grep -qxF "$v" || { echo "DOC-NOT-LABEL $v"; bad=1; }
    printf '%s\n' "$allow"  | grep -qxF "$v" || { echo "DOC-NOT-ALLOWED $v"; bad=1; }
  done
  return "$bad"
}

@test "pack files exist and every relative .md path DOMAIN.md cites resolves from its directory" {
  local root; root="$(_root)"
  [ -f "$root/$PACK/DOMAIN.md" ]
  [ -f "$root/$PACK/MEMORY.example.md" ]
  local rel n=0
  for rel in $(grep -oE '\.\./[A-Za-z0-9_./-]+\.md' "$root/$PACK/DOMAIN.md" | LC_ALL=C sort -u); do
    n=$((n + 1))
    [ -f "$root/$PACK/$rel" ] || { echo "dangling reference: $rel"; false; }
  done
  [ "$n" -ge 2 ]   # the guide and the orchestrator guide at least -- a pack citing nothing is a defect
}

@test "every fenced rigctl verb in DOMAIN.md is a real, allowlisted agent verb (forward drift)" {
  local root; root="$(_root)"
  local labels allow verbs
  labels=$(_rigctl_labels "$root/bin/rigctl");            [ -n "$labels" ]
  allow=$(_watcher_allow "$root/src/drvps_rigctl.py");    [ -n "$allow" ]
  verbs=$(_doc_verbs "$root/$PACK/DOMAIN.md");            [ -n "$verbs" ]
  run _forward_check "$labels" "$allow" "$verbs"
  [ "$status" -eq 0 ] || { echo "domain pack drift:"; echo "$output"; false; }
}

@test "positive control: a drifted copy of DOMAIN.md fails the forward check on the drifted verb" {
  local root d fence; root="$(_root)"; d="$(mktemp -d)"; fence=$(printf '\140\140\140')
  cp "$root/$PACK/DOMAIN.md" "$d/DOMAIN.md"
  printf '%s\nrigctl nosuchverb <id>\nx=$(rigctl embeddedbogus foo | jq -r .stdout)\n%s\n' "$fence" "$fence" >> "$d/DOMAIN.md"
  local labels allow verbs
  labels=$(_rigctl_labels "$root/bin/rigctl"); allow=$(_watcher_allow "$root/src/drvps_rigctl.py")
  verbs=$(_doc_verbs "$d/DOMAIN.md")
  run _forward_check "$labels" "$allow" "$verbs"
  [ "$status" -ne 0 ]
  [[ "$output" == *"DOC-NOT-LABEL nosuchverb"* ]]
  [[ "$output" == *"DOC-NOT-LABEL embeddedbogus"* ]]   # the embedded form is seen too
  rm -rf "$d"
}

@test "no fenced agent instruction uses sudo, su, doas, virsh, qemu or /dev/kvm" {
  local root f; root="$(_root)"
  for f in "$root/$PACK/DOMAIN.md" "$root/$PACK/MEMORY.example.md" "$root/share/skills/drvps/SKILL.md"; do
    run bash -c "$(declare -f _fenced); _fenced '$f' | awk '\$1==\"sudo\"||\$1==\"su\"||\$1==\"doas\"||\$1==\"virsh\"||\$1 ~ /^qemu/'"
    [ -z "$output" ] || { echo "privileged instruction in $f: $output"; false; }
    # a fenced line may MENTION /dev/kvm only as a negative ("never ... /dev/kvm"); never as an operand
    run bash -c "$(declare -f _fenced); _fenced '$f' | grep -F '/dev/kvm' | grep -viE '\\b(never|no|not)\\b'"
    [ -z "$output" ] || { echo "/dev/kvm as an operand inside a fence in $f: $output"; false; }
  done
}

@test "no private environment leaks into the public pack" {
  local root f; root="$(_root)"
  for f in "$root/$PACK/DOMAIN.md" "$root/$PACK/MEMORY.example.md"; do
    run grep -nE '/home/|\$HOME|continuation|weft' "$f"
    [ "$status" -ne 0 ] || { echo "private path or note in $f: $output"; false; }
    # a tilde path is allowed only for the agent's own ~/.claude
    run bash -c "grep -oE '~/[A-Za-z0-9_./-]*' '$f' | grep -vE '^~/\.claude'"
    [ -z "$output" ] || { echo "unexpected home-relative path in $f: $output"; false; }
  done
}

@test "the create examples read the VM id from the result envelope (DOMAIN.md and SKILL.md)" {
  local root f; root="$(_root)"
  for f in "$root/$PACK/DOMAIN.md" "$root/share/skills/drvps/SKILL.md"; do
    run grep -nE '\$\(rigctl create[[:space:]]' "$f"     # token boundary: createX must not satisfy this
    [ "$status" -eq 0 ] || { echo "no envelope-reading create example in $f"; false; }
    while IFS= read -r line; do
      [[ "$line" == *"jq"* && "$line" == *".stdout"* ]] || { echo "create example does not read .stdout: $line"; false; }
    done <<< "$output"
    run grep -nF 'prints its id' "$f"
    [ "$status" -ne 0 ] || { echo "misleading create comment in $f: $output"; false; }
  done
}

@test "SKILL.md and DOMAIN.md state the same boundary: one command, no sudo, no /dev/kvm" {
  local root f; root="$(_root)"
  # prose wraps: match on the newline-flattened text, never line by line
  local flat
  for f in "$root/$PACK/DOMAIN.md" "$root/share/skills/drvps/SKILL.md"; do
    flat=$(tr '\n' ' ' < "$f" | tr -s ' ')
    [[ "$flat" =~ [Nn]o\ sudo ]]   || { echo "$f does not state 'no sudo'"; false; }
    [[ "$flat" == *"/dev/kvm"* ]]  || { echo "$f does not mention /dev/kvm"; false; }
    [[ "$flat" == *"rigctl"* ]]    || { echo "$f does not name rigctl"; false; }
  done
}

@test "MEMORY.example.md points at a DOMAIN.md that exists in the tree at the installed layout" {
  local root p rel; root="$(_root)"
  p=$(grep -oE '/opt/distro-rig-vps/[A-Za-z0-9_./-]+DOMAIN\.md' "$root/$PACK/MEMORY.example.md" | head -1)
  [ -n "$p" ]
  rel="${p#/opt/distro-rig-vps/}"
  [ -f "$root/$rel" ] || { echo "memory pointer targets a file not in the tree: $rel"; false; }
}
