# distro-rig-vps — agent domain

Compact orientation for an AI agent (or any automation) that drives a `distro-rig-vps` rig. It is
deliberately short and deliberately partial: the complete command contract is `docs/AGENT-GUIDE.md`,
and `rigctl` itself is the final word. Where this file disagrees with either, they win.

## When to load this domain

Load it when a task says things like: "use drvps", "use the rig", "run this in a disposable VM",
"test this on Fedora / Ubuntu / CentOS", "give the agent root without host root", "break the
machine and recreate it".

## Mental model

- The rig is **operator-managed** KVM/libvirt on one Linux host. The operator installs it, builds
  the golden images, and owns the host network, the egress policy and the package cache.
- You are an **ordinary, unprivileged host account** in the `drvpsctl` group. The rig grants you no
  sudo, no `/dev/kvm`, no libvirt. You never run `sudo`, `virsh` or `qemu`, and you never need the
  project source. Your whole interface is one command: **`rigctl`**.
- Inside a VM you created you are **root, unrestricted**. Break it however the task needs, then
  `recreate` it from its pinned base.

## Start

```bash
rigctl distros                                       # the goldens the operator built: id  distro  built_at
vmid=$(rigctl create work fedora44 | jq -r 'select(.status=="ok" and .exit_code==0).stdout' | tr -d '[:space:]')
rigctl wait "$vmid"                                  # boot + cloud-init + ssh readiness
rigctl exec "$vmid" 'id -u; uname -r'                # -> 0 and the guest kernel, in the envelope's .stdout
```

`rigctl` prints one JSON result envelope per call (`status`, `exit_code`, `stdout`, `stderr`,
`reqid`, ...). `create` returns the new VM id in `.stdout`; `exec` returns the guest's stdout there.
Two exceptions on success: `pull` streams the raw file bytes and `console-dump` prints console text.

## Lifecycle

```bash
rigctl create <name> <distro> [ttl] [mem] [cpus] [--idem KEY]   # ttl is HOURS (integer)
rigctl use <name> --from-snap <snap-id> [--ttl H] [--idem KEY]  # clone from one of YOUR snapshots
rigctl list                                                     # id  state  name  artifact_id  (all users' VMs)
rigctl status <id>
rigctl inspect <id>
rigctl wait <id>
rigctl exec <id> 'cmd'
rigctl exec-detach <id> 'cmd'                                   # -> a job id; then exec-status / exec-output / exec-errors
rigctl push <id> <localfile> <remote>
rigctl pull <id> <remote>
rigctl console-dump <id>
rigctl snapshot <id> [--notes STR] [--idem KEY]                 # freeze installed state (secrets scrubbed)
rigctl snap-ls
rigctl recreate <id> [--idem KEY]                               # back to the pinned base; wipes changes
rigctl destroy <id> [--idem KEY]
```

## What bites — current, verified behavior

- **Target existing VMs by their generated id.** `create` and `use` take a human name; every verb
  on an existing VM takes its generated `drvps-vm-<hex>` id, not the name. The name is a label.
- **`status` on an unknown id returns `ok` with empty stdout.** It is a store read, not an
  aliveness probe. Ask `rigctl list` or `rigctl inspect <id>` whether a VM exists.
- **Goldens are operator infrastructure, never cleanup targets.** A VM's pinned base is a golden
  or one of your own snapshots; the last column of `rigctl list` is the artifact the VM was cloned
  FROM. Delete only your own VMs (`destroy`) and your own snapshots (`snap-rm`); never treat a
  golden as yours.
- **`list` shows every user's VMs.** "Is this mine?" is a question, not an assumption; mutating verbs
  refuse VMs you do not own.
- **Every VM has a mandatory TTL, in hours** (the rig's default as shipped is 24; the operator can
  change it), and is reaped when it expires. Snapshot what you want to keep.
- **The guest has no general internet route.** Package installs work through the rig's cache
  (`dnf`/`apt`); the configured mock ports are the other default exception; anything more is an
  operator decision.
- **A golden holds its upstream image plus whatever its recipe baked in.** Task-specific
  dependency installs on a golden-based VM still take time — a long install is not a hang. A VM
  made with `use --from-snap` carries the installed state of that snapshot.
- **`recreate` is a re-clone, not a repair.** Everything inside the VM is gone; the pinned base —
  the golden, or the snapshot from `use --from-snap` — is untouched.
- **Timeouts and lost acknowledgments are INDETERMINATE for mutations.** The watcher runs requests
  one at a time; a lifecycle op can run ~900 s while `rigctl` waits 360 s by default. Pass
  `--idem <key>` on the FIRST attempt of any mutation: re-issuing the same command with the same key
  replays the recorded result or answers `indeterminate` — it never double-executes. Without a key,
  reconcile first — `list`/`status` for lifecycle verbs, `snap-ls` for snapshots, a probing `exec` for
  guest-side effects — and never let an inconclusive check justify a blind retry. Reads are always
  safe to repeat.
- **Results are private by default** (`0600` plus a POSIX ACL for your account). A rig may run the
  legacy group-readable mode; ask the operator before moving a secret through `exec`/`pull` output.
- **Group membership needs a fresh login.** If `rigctl` cannot reach the submit socket right after
  the operator added you to `drvpsctl`, start a new session instead of retrying in the old one.
- **Egress requests and service-class VMs need the separate `drvpsvc` grant**; a non-member is
  refused.

## Authority

- Complete contract — every verb, flag, error and recovery case: `../../../docs/AGENT-GUIDE.md`
- Service-class VMs and long-lived orchestrators: `../../../docs/ORCHESTRATOR-GUIDE.md`
- Claude Code adapter: `../../skills/drvps/SKILL.md` (installed per user by `drvps-skill-install`)
