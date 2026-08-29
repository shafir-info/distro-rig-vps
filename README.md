# distro-rig-vps (`dr-vps`)

**Root for the agent. Not the host.**

[![CI](https://github.com/shafir-info/distro-rig-vps/actions/workflows/ci.yml/badge.svg)](https://github.com/shafir-info/distro-rig-vps/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)

Give a coding agent — or a CI job, or a test harness — **root inside a disposable, real-boot Linux
VM** with its own kernel: install packages, run real systemd, rewrite the firewall, load kernel
modules, wreck the OS — then `recreate`, and the machine is back to its pinned base.

The rig **grants that account no host sudo, no `/dev/kvm`, no libvirt**. Its only capability over the
rig is a constrained socket API. The guest has **no general route** to the internet, the host, or
sibling guests — the default exceptions are the rig's own SSL-bumping package cache and the
configured mock ports. **Package access is not internet access:** by default `dnf` and `apt` work
through the cache while `curl https://example.com` does not.

Self-hosted, on one Linux host with KVM/libvirt. Each VM is a copy-on-write overlay on a
**digest-pinned base** — a golden image the operator built, or a snapshot captured from a VM.

**Install the rig once. After that, agents just use `rigctl`.** The operator installs and maintains
the rig; the agent configures no KVM, libvirt, networking or images, and never needs sudo. Once the
operator adds it to the `drvpsctl` group, it drives the ordinary VM lifecycle through one command —
create, exec, snapshot, recreate, destroy (service-class VMs and egress requests need the separate
`drvpsvc` grant).

> Containers stop at the kernel boundary. This rig starts there.

<p align="center">
  <img src="media/demo.gif" width="880"
       alt="An unprivileged account outside the wheel, sudo, kvm and libvirt groups, unable to use non-interactive sudo or read /dev/kvm, creates a Fedora VM through one socket request, gets uid 0 inside it, writes a systemd unit that PID 1 starts and reports active, fails to reach a public address, deletes the rpm database and the dnf and systemctl binaries until both report BROKEN, then recreates the VM from its pinned golden and finds the marker gone and both tools working again.">
</p>

<p align="center">
  <sub>A scripted live run — <a href="media/record-demo.sh">the proof loop</a> ·
  <a href="media/record-demo-nested.sh">the driver that recorded it</a> ·
  <a href="media/demo.cast">the raw cast</a> · <a href="media/README.md">how it was made</a>.
  Commands execute for real and their output is never substituted. It is recorded inside a
  <em>disposable rig running in a VM</em>, by a purpose-made unprivileged account, so the capture
  carries no operator's identity; same code, same boundary. It is the short version — the package
  cache and egress allowlist are covered by the loop below, not by the GIF.</sub>
</p>

---

## Root in the guest — own kernel, own PID 1, wreck and recreate

**Inside the guest:**

- `uid=0` on a real VM with its own kernel and a real PID 1 `systemd` — SELinux, firewall daemons
  and boot order run on the guest's own kernel and boot, not in a shared-kernel namespace
- install distro packages (`dnf`, `apt`) through the cache; author a unit and watch PID 1 start it
- rewrite the firewall, load kernel modules, delete the package database and the tooling — the OS
  is genuinely broken; the loop below can even panic the kernel
- `recreate`: a fresh copy-on-write clone of the pinned base — not a repair, not a rollback; the
  damage is gone
- any golden the operator built: nine distro recipes ship, five built and live-validated end to end
  (see [Multi-distro](#multi-distro))

**On the host, the rig never grants:**

- sudo, `/dev/kvm` or libvirt access — the recording shows its purpose-made account outside
  `wheel`/`sudo`/`kvm`/`libvirt`, then checks non-interactive sudo and `/dev/kvm` readability
- any write into rig state — the request spool is `drvps`-only `0700`; the agent's sole path is the
  socket
- a general internet route for the guest — deny-by-default egress; the package cache and the
  configured mock ports are the only default exceptions
- root to the watcher that executes the agent's verbs — it runs as `drvps`, never root

The recording above shows the host probes, the unit, the blocked egress, the wreck and the
`recreate`; the proof loop below adds the package install.

<sub>*Latest stable release: `v0.2.0`. Current pre-release: `v0.3.0-beta.2`. Which gates ran, on
what host, and what is knowingly unproven: [docs/RELEASE-EVIDENCE.md](docs/RELEASE-EVIDENCE.md).
Pre-1.0 — only the latest version is supported ([SECURITY.md](SECURITY.md)).*</sub>

---

## Agent quick start (four commands)

Everything the agent needs is `rigctl`, run as an ordinary account in the `drvpsctl` group. It
prints the watcher's JSON result envelope: `exec` puts the guest's stdout in `.stdout`, and `create`
returns the new VM id there (`pull` streams raw file bytes and `console-dump` prints console text
instead).

```bash
rigctl distros                                       # the goldens the operator built
vmid=$(rigctl create work fedora44 | jq -r 'select(.status=="ok" and .exit_code==0).stdout' | tr -d '[:space:]')
rigctl wait "$vmid"                                  # boot + cloud-init + ssh readiness
rigctl exec "$vmid" 'dnf -y install git && id -u && uname -r'
```

No sudo, no libvirt CLI, no `/dev/kvm`, no image or network setup — the operator owns those. The
agent gets the constrained lifecycle API and unrestricted root inside its VM. Every verb, the
envelope and the failure modes: [`docs/AGENT-GUIDE.md`](docs/AGENT-GUIDE.md). Point the agent's
memory or instruction file (`CLAUDE.md`, `AGENTS.md`, ...) at
[`share/agent-context/drvps/DOMAIN.md`](share/agent-context/drvps/DOMAIN.md) — a compact,
drift-tested orientation — and after that "use drvps" is enough;
[`MEMORY.example.md`](share/agent-context/drvps/MEMORY.example.md) is the entry to copy.
(`drvps-skill-install` is the Claude Code adapter for the same domain — SEAM, offline-tested, see
[STATUS.md](STATUS.md).)

---

## Why a VM and not a container

If Docker is enough for the job, use Docker. Containers isolate processes on a shared kernel; this
rig hands the agent a whole disposable machine — its own kernel, its own boot — that it is allowed
to destroy. It exists for the work where "docker is not a real machine" bites:

| Need | Container | `distro-rig-vps` |
|---|---|---|
| Real kernel boot (not merely systemd as PID 1) | no — shared kernel | yes — own kernel, own boot |
| Kernel modules, SELinux, firewall daemons | limited / shared kernel | full, per-guest kernel |
| Destructive testing (`rm -rf /`, fs corruption, sysrq panic) | risky or impossible | safe — COW overlay, `recreate` re-clones the pinned base |
| Multi-distro matrix from one host | painful | recipe-driven goldens |
| Untrusted driver gets root | usually needs host privilege | mediated socket only; watcher never root |
| Guest stays off the public internet | hard | deny-by-default nftables + SSL-bump package cache |

### Who this is for

- AI coding agents that need root on a real OS, not on a namespace
- installer, package and deploy testing across distros
- systemd service and boot-order testing
- SELinux, firewall and kernel-module work
- destructive-recovery drills — break it, watch it, `recreate`
- multi-distro compatibility matrices from one host

### Who this is not for

**This is not a high-density hosted sandbox platform.** It trades millisecond startup, multi-tenancy
and multi-host orchestration for full-machine Linux semantics and a small, self-hosted trust
boundary.

- multi-tenant hosting — one rig is **one** agent trust domain; do not co-tenant
  mutually-distrusting agents
- process isolation that a container already covers
- a security boundary against a root attacker on the host, or a zero-trust sandbox — the egress
  fence is a test-confinement tool
- anything public-facing — nothing in this rig listens beyond the host

Everything deliberately **not** claimed is listed under
[Explicitly not claimed](#explicitly-not-claimed).

---

## Proof loop: root, blocked egress, wreck, recreate (real commands)

Everything below runs as the **unprivileged agent account**. Nothing here needs sudo. `rigctl`
prints a JSON result envelope; the `# ->` comments describe the envelope's `.stdout` field, which is
why the `create` line pipes through `jq`.

```bash
# ---- HOST: confirm the driver has no hypervisor privilege --------------------
id -nG                                    # drvpsctl — and NOT wheel / kvm / libvirt
test -r /dev/kvm || echo "NO /dev/kvm"    # the hypervisor device is not even readable

# ---- create a real Fedora VM through the socket ------------------------------
vmid=$(rigctl create demo fedora44 | jq -r 'select(.status=="ok" and .exit_code==0).stdout' | tr -d '[:space:]')
rigctl wait "$vmid"                                  # boot + cloud-init + ssh readiness

# ---- GUEST: uid 0, real PID 1, real package manager --------------------------
rigctl exec "$vmid" 'id -u'                          # -> 0
rigctl exec "$vmid" 'systemctl is-system-running'    # -> running|degraded  (a real systemd, not a shim)
rigctl exec "$vmid" 'dnf -y install httpd && systemctl enable --now httpd'

# ---- the fence: an unallowlisted public address is unreachable ---------------
rigctl exec "$vmid" 'curl -s --max-time 3 https://example.com >/dev/null || echo EGRESS_BLOCKED'

# ---- wreck it on purpose -----------------------------------------------------
# Fedora's rpm database lives at /usr/lib/sysimage/rpm; removing the legacy
# /var/lib/rpm alone is survivable, so target the real one plus the tooling.
rigctl exec "$vmid" 'touch /BROKEN_BY_AGENT; rm -f /usr/bin/dnf /usr/bin/systemctl; rm -rf /usr/lib/sysimage/rpm'
rigctl exec "$vmid" 'dnf --version >/dev/null 2>&1 || echo "dnf: BROKEN"'
rigctl exec "$vmid" 'echo c > /proc/sysrq-trigger'   # optional: kernel panic. This exec dies with the guest.

# ---- reset from the pinned base ----------------------------------------------
rigctl recreate "$vmid"
rigctl exec "$vmid" 'test ! -e /BROKEN_BY_AGENT && echo CLEAN_RESET; dnf --version >/dev/null && echo "dnf: back"'

rigctl destroy "$vmid"
```

`create` takes a human NAME and returns the VM **id** (`drvps-vm-…`); subsequent VM-targeting verbs
use that id (the name is just a label — see [`docs/AGENT-GUIDE.md`](docs/AGENT-GUIDE.md)).

The recording above follows this same VM lifecycle. Replay it with
`asciinema play media/demo.cast`, or re-record it on your own rig with `media/record-demo.sh`.

---

## Verification status — what is actually proven

**LIVE** = proven on real KVM. **SEAM** = offline suite only. **GATED** = built and tested, disabled
by default pending an operator decision.

| Area | Status |
|---|---|
| Core rig (identity, store, doctor, image, storage, net, domain, CLI) | **LIVE** |
| Agent control loop (socket ingress → never-root watcher → verb whitelist) | **LIVE** |
| Guest-exec gate (positive closed-shape proof, with a `--gate-selftest` positive control) | **LIVE** |
| Egress fence (deny-by-default nft + periodic root re-apply) | **LIVE** |
| SSL-bump package cache (squid + name-constrained rig CA) | **LIVE** |
| Snapshots + per-client owner-scoping (SO_PEERCRED-stamped) | **LIVE** |
| Console-log observability (drvps-readable, DoS-bounded) | **LIVE** |
| Installer, nested bar, all five built goldens (fedora44, centos9, ubuntu22/24/26) | **LIVE (nested)** |
| Golden builds: dnf + apt families | **LIVE** · zypper/apk families **SEAM** |
| Service plane: service-class + per-account quota gate, idempotency, private result ACLs | **LIVE** |
| Keep-secrets restore (S6) | **LIVE + GATED** (off by default) |
| Egress splice destinations | **WIRED, container-verified** (bare-metal pending; off until an operator opens one) |
| `drvps-top` dashboard, firewalld interop, skills pack | **SEAM** (live runs pending) |
| Offline suite | **GREEN** — 792 bats tests / 24 suites, plus the python + sh suites; shellcheck 0 errors |

[STATUS.md](STATUS.md) is the **authoritative** table: exact evidence per subsystem, every trust
boundary, and every open deferral. Read it before relying on a specific guarantee.

---

## How the boundary is drawn

<p align="center">
  <img src="media/architecture.svg" width="900"
       alt="Three stacked planes. Agent plane: an AI coding agent or CI job with no sudo, no /dev/kvm, no libvirt and no write into rig state, whose only rig access is drvpsctl membership on the submit socket. It sends one validated request via rigctl to the host control plane: a systemd socket, an accepter that stamps the caller uid from SO_PEERCRED, a never-root watcher with a fixed verb whitelist, and per-verb authorization including a closed-shape proof for guest input and output. That drives libvirt/KVM into the guest plane: a disposable VM with root, real PID 1 systemd and its own kernel, on a copy-on-write overlay over a pinned base — a golden or a snapshot — on an isolated network with deny-by-default nftables.">
</p>

<details>
<summary>The same thing as plain text</summary>

```text
  AGENT / CI  ──────────────────────────  no sudo · no /dev/kvm · no libvirt · no rig-state write
      │
      │  rigctl: ONE validated request
      ▼
  /run/drvps-submit.sock            (systemd socket, SocketGroup=drvpsctl)
      │
      ▼
  drvps-rigsubmit    (User=drvps)   validate reqid/size/JSON, stamp the caller's uid from
      │                             SO_PEERCRED, atomically write requests/<reqid>.json
      │                             — requests/ is drvps-only 0700: the agent has NO spool write
      ▼
  drvps-rigctl watcher (User=drvps, NEVER root)
      │   fixed verb whitelist  ->  per-verb authorization  ->  run
      ▼
  libvirt / KVM
      │
      ▼
  DISPOSABLE VM   root inside · real systemd · COW overlay on a pinned base (golden or snapshot)
                  isolated simnet · deny-by-default nftables
                  default: cache + mock ports · optional operator-approved splices
```

</details>

Execution is **unrestricted inside the disposable guest**; the agent's authority over the host stays
constrained. That sentence is the whole design, and it is deliberately narrower than "secure root for
agents".

### The four identities

| Identity | Privilege | Role |
|---|---|---|
| **operator** | a human sudoer | runs the one-time installer, builds goldens, break-glass console, approves egress |
| **agent** | an ordinary account: no sudo, no `/dev/kvm`, no libvirt | submits verbs over the socket; in the default private-result mode reads only its own results |
| **`drvps`** | service account in `kvm`/`libvirt`/`qemu`, **never root** | owns the state; runs the watcher, accepter and reaper |
| **guest VM** | **root**, inside a disposable COW overlay | the thing the agent is allowed to destroy |

The agent is a normal Unix account and keeps whatever ordinary permissions it already had. What the
rig constrains is its authority *over the rig*: it cannot write the spool, reach rig state, or drive
libvirt except through the socket.

### The three planes

| Plane | Who runs it | Host egress | What it does |
|---|---|---|---|
| **BUILD** | operator (`dr-vps build`) | controlled (fetch upstream image) | fetch → verify sha256 → bake → digest → register a golden |
| **RUN** | operator or watcher | none (fenced) | clone an overlay off a pinned base (golden or snapshot), boot a throwaway VM |
| **CONTROL** | the agent (`rigctl`) | none (fenced) | submit gated verbs to a never-root watcher |

The agent never touches the BUILD plane. Goldens are operator-supplied and immutable.

---

## What the agent can do

Abridged, for orientation. The **drift-tested complete surface** is
[`docs/AGENT-GUIDE.md`](docs/AGENT-GUIDE.md), kept code-true by `tests/agent-guide.bats`; the
authoritative verb tables are `VM_VERBS` + `GLOBAL_VERBS` in `src/drvps_rigctl.py` (on any drift, the
code wins). No sudo, no libvirt, no host filesystem access through the rig.

```bash
# discover
rigctl distros                                   # goldens the operator built: id  distro  built_at
rigctl version                                   # rig version + which build is live

# lifecycle
rigctl create <name> <distro> [ttl] [mem] [cpus] [--class service] [--idem KEY]
rigctl use <name> --from-snap <snap-id> [--ttl H] [--mem M] [--cpus N] [--restore-secrets]
rigctl list
rigctl status <id>                               # state | generation | artifact_id | egress_gen
rigctl inspect <id>                              # host-side facts; diagnoses BROKEN/undefined VMs
rigctl wait <id>                                 # boot + cloud-init + ssh; names WHY on timeout
rigctl recreate <id> [--idem KEY]                # drop overlay, re-clone the pinned base
rigctl destroy <id> [--idem KEY]

# run things in the guest
rigctl exec <id> 'cmd'                           # unrestricted INSIDE the fenced guest
rigctl exec-detach <id> 'cmd'                    # -> a job id, survives the per-exec cap
rigctl exec-status <job>
rigctl exec-output <job>
rigctl exec-errors <job>
rigctl push <id> <localfile> <remote>
rigctl pull <id> <remote>                        # raw bytes to stdout, binary-safe, bounded

# see what the guest is doing
rigctl console-dump <id>                         # bounded serial-console snapshot

# snapshots (yours only, content-addressed)
rigctl snapshot <vm> [--keep-secrets] [--notes STR] [--idem KEY]
rigctl snap-ls
rigctl snap-show <id-or-name>
rigctl snap-rm <id-or-name> [--idem KEY]

# request an egress opening (drvpsvc members; a root operator decides)
rigctl egress add-splice <host> [port]
rigctl egress remove-splice <host> [port]
rigctl egress list
rigctl egress status <reqid>
```

`inspect`, `console-dump` and `wait` are the primary "what is my guest doing" tools — `wait` returns
a structured reason (`no-ip`, `ssh-probe-failed`, …) instead of a bare timeout.

### What the rig does not expose

- The rig API does not surface the host journal or raw libvirt state, and in the default
  private-result mode one member cannot read another's result payloads. Under the legacy
  `DR_VPS_RESULT_PRIVATE=0` opt-out, result envelopes become group-readable.
- Guests get no general internet route — only the cache, the configured mock ports, and any
  operator-approved splice destination.
- Before an agent-requested guest→host channel opens, the gate proves a **positive closed shape**
  over the live domain XML: only whitelisted device classes plus benign libvirt auto-defaults, no
  `qemu:` namespace, storage restricted to the registered overlay, seed ISO and pinned base with no
  mirror, network-backed disk or unexpected host path, and every serial and console a `pty`. The
  full list is under [Security model](#security-model).

### Operator-visible

```bash
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps doctor    # capability + golden integrity + health
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps list
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps console <id>   # break-glass serial attach
systemctl status drvps-rigctl
journalctl -u drvps-rigctl
```

Plus the audit trail (`…/spool/audit.log`), bounded console logs, and `drvps-top` — a read-only
dashboard (operator TUI + member viewer over one frozen feed contract). `drvps-top` is offline-tested;
its live publisher/viewer run is still pending (see [STATUS.md](STATUS.md)).

---

## Quick start (operator)

Evaluate this on a spare or nested KVM host with a disposable account — not on a machine you care
about. The installer is a privileged, host-modifying one-time step.

**1. Stage the tree root-owned.** The installer refuses to run from a user-owned checkout, by
design — root executes these files.

```bash
git clone https://github.com/shafir-info/distro-rig-vps.git distro-rig-vps
sudo install -d -o root -g root -m 0755 /opt/distro-rig-vps
sudo cp -a distro-rig-vps/. /opt/distro-rig-vps/
sudo chown -R root:root /opt/distro-rig-vps
sudo chmod -R u=rwX,go=rX /opt/distro-rig-vps
sudo restorecon -RF /opt/distro-rig-vps 2>/dev/null || true   # SELinux hosts
```

**2. Install.**

```bash
sudo /opt/distro-rig-vps/bin/dr-vps-setup --yes
```

**3. Re-login** (group changes need a fresh session), then build a golden. The agent cannot build —
`build` runs on the host BUILD plane, by design.

```bash
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps build /opt/distro-rig-vps/etc/recipes/fedora44.json
```

**4. Grant an agent access**, then have it re-login.

```bash
sudo usermod -aG drvpsctl <agent-user>
```

Step-by-step first install with the known papercuts (`--force-squid`, SELinux labeling, firewalld):
[`docs/INSTALL-RUNBOOK.md`](docs/INSTALL-RUNBOOK.md). Updating a deployed rig:
[`docs/UPDATE-RUNBOOK.md`](docs/UPDATE-RUNBOOK.md).

### What the installer changes on your host

| Change | Purpose |
|---|---|
| `drvps` service account + `drvpsctl` group | runs the rig (never root); grants mediated agent access |
| systemd units: `drvps-rigsubmit.socket`, watcher, reaper, `drvps-egress` oneshot + timer | ingress, execution, TTL cleanup, fence re-apply |
| libvirt network `simnet` (bridge `drvps0`) | isolated guest network, internal DNS off |
| nftables ruleset | deny-by-default guest egress |
| squid + a name-constrained rig CA | allowlisted, SSL-bumping package cache |
| firewalld rich rules + zone binding (if firewalld is active) | keeps guest→cache reachable |
| `/opt/distro-rig-vps` | the installed program tree (root-owned) |
| state + spool directories | goldens, overlays, store DB, requests/results, audit log |

`dr-vps-setup` is idempotent and re-entrant; it also supports `--reapply-egress` and `--uninstall`
(uninstall destroys only domains proven store-owned, by UUID).

### Host requirements

```text
qemu-kvm  libvirt  virt-install  virt-customize (guestfs-tools)  qemu-img
cloud-image-utils (cloud-localds)  genisoimage  nftables  squid  openssl
xmllint (libxml2)  jq  sqlite3  flock  inotify-tools  acl (setfacl/getfacl)  python3  bash (4.4+)  ssh
```

Test suite additionally needs `bats` and `shellcheck`.

### The operator CLI

```bash
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps doctor
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps build <recipe.json>
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps verify <file> <sha256> [sig]
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps distros
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps create <name> <distro> [--net simnet] [--ttl H] [--mem M] [--cpus N]
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps list
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps recreate <id>
sudo -u drvps -H /opt/distro-rig-vps/bin/dr-vps destroy <id>
```

Note the difference: the **operator** CLI takes flags (`--ttl H`); the **agent** `rigctl create`
takes positionals (`create <name> <distro> [ttl] [mem] [cpus]`).

---

## Multi-distro

The core is distro-agnostic; every per-distro specific lives in a **recipe** (`etc/recipes/`) keyed
by package-manager **family**. Nine recipes ship — and their verification levels genuinely differ:

| Recipe | Family | Upstream sha | Status |
|---|---|---|---|
| `fedora44`, `centos9` | dnf | pinned | **LIVE** — built and driven through the full nested bar |
| `ubuntu22`, `ubuntu24`, `ubuntu26` | apt | pinned | **LIVE** — built on 12 GB goldens via recipe `disk_size` |
| `rocky9` | dnf | `PIN_ME` | family LIVE; **operator must pin the vendor sha before building** |
| `debian13` | apt | `PIN_ME` | family LIVE; **operator must pin the vendor sha before building** |
| `opensuse-leap` | zypper | `PIN_ME` | **SEAM** — family profile offline-tested, live acceptance pending |
| `alpine` | apk | `PIN_ME` | **SEAM** — family profile offline-tested, live acceptance pending |

### Which HOSTS the installer is proven on

Guest goldens and host support are different questions. Every cell below is drawn from
[STATUS.md](STATUS.md). Cells marked **†** are operator-reported deployments rather than recorded
gate runs; STATUS.md carries the same caveat. Nothing here is inferred.

| Host family | Installer evidence |
|---|---|
| Fedora | **bare metal** — 0.2.0 live-deployed on Fedora 44; also a nested L1 |
| Ubuntu | **bare metal** — 26.04 in real use **†**; nested L1 (22.04 / 24.04 / 26.04), full install bar; container tier |
| CentOS Stream / el9 | **nested L1** (centos9), full install bar; container tier |
| Rocky | container tier (rootless-podman e2e, real squid) |
| Debian | container tier (rootless-podman e2e, real squid) |

"Container tier" means the installer and egress path were exercised end to end in a disposable
rootless container with a real squid — not that a full rig has been run on that family's bare
metal. A verbatim operator `tests/release-gate.sh --live` run remains an operator step.

`upstream_sha256` is **fail-closed**: a build refuses to proceed until `sha256sum` matches, so a
`PIN_ME` recipe cannot silently build something unverified.

An optional `disk_size` (a qemu-img size like `"12G"`) **grows the golden's virtual disk** at build
time — applied *after* the sha verify (so `upstream_sha256` still checks the original download, no
re-pinning) and *before* bake/digest, so every VM cloned from that golden gets the bigger disk and
cloud-init `growpart` expands the guest root on first boot. The three `ubuntu*` recipes set
`"disk_size": "12G"` because the stock Ubuntu cloud image (~2–3.5 GB root) has no room for the rig
install; `fedora44`/`centos9` ship a large enough disk already. Ubuntu's cloud-image URLs are
**rolling**, so `upstream_sha256` drifts when the vendor republishes — on a sha mismatch, re-pin from
the vendor `SHA256SUMS` beside `upstream_url`.

**To add a distro within one of the four existing package-manager families** (dnf, apt, zypper, apk):
drop a recipe with its `family`, minimal cloud-image URL + sha, an optional `disk_size`, and (for
dnf/zypper mirrorlist distros) a `repo_content` pinning the official master; add that master to
`etc/fleet.json` `mirror_allowlist`; re-apply the egress. **No runtime code change is needed within
an existing family** — a brand-new package-manager family does need an implementation.

---

## Networking: fenced guests, working package installs

A test VM has no general route to the host, its siblings, or the internet. By default it can reach
only the rig's package cache and the configured mock ports; a root operator may additionally approve
explicit splice destinations. The four baseline layers below are driven by the operator-owned
`etc/fleet.json` (nothing is hardcoded in code); approved splices are added separately, from the
root-controlled egress request store:

1. **Isolated libvirt network `simnet`** — own bridge (`drvps0`), DHCP on, internal DNS off.
2. **nftables deny-by-default** — only the `simulated_allow` cache CIDR/port and the configured mock
   ports are opened; everything else, IPv6 included, is dropped by policy.
3. **A squid cache** owning the whole `squid.conf`, with a method/port/dstdomain-constrained,
   SSRF-checked mirror allowlist. It **SSL-bumps** allowlisted HTTPS mirrors so package files are
   cached and reused across VMs. Integrity is unaffected: the guest's package manager still
   GPG/Release-verifies the cached bytes — **cache is speed, never trust**.
4. **VM↔VM L2 isolation** via `<port isolated='yes'/>` on the NIC (nftables is L3-only).

The fence is re-applied every boot and re-verified every ~120 s by a root `drvps-egress` oneshot +
timer, which re-stamps a world-readable generation marker on tmpfs. The non-root rig can read but not
forge it; if the marker is missing or stale, VM creation and guest-exec **fail closed** (exit 24).

Beyond the default allowlist, a `drvpsvc` member can *request* a splice destination with
`rigctl egress add-splice`; it stays closed until a root operator reviews and approves it. That
feature is off until an operator opens a destination.

### Adding an allowlist entry without a full reinstall

```bash
sudo /opt/distro-rig-vps/bin/dr-vps-setup --reapply-egress
```

That regenerates the squid allowlist + nft and reloads the units. **Caveat:** if the change adds an
HTTPS mirror, the cache CA's `nameConstraints` must widen, so the CA is **rotated** — existing
goldens trust the *old* CA, so HTTPS-through-squid fails for them until they are **rebuilt**. A change
touching only nft or non-HTTPS allowlisting leaves goldens unaffected.

---

## Security model

Full design and rationale: [`CONCEPT.md`](CONCEPT.md). Canonical trust boundaries:
[`STATUS.md`](STATUS.md). Reporting: [`SECURITY.md`](SECURITY.md).

<p align="center">
  <img src="media/boundary-card.svg" width="880"
       alt="Side-by-side comparison. On the host: an ordinary unprivileged account, not in wheel, kvm or libvirt; /dev/kvm not readable; no write access to the spool; its only rig access is the submit socket and a fixed verb list. Inside the guest: uid 0, actual root; real systemd and real kernel; free to install, break, panic and corrupt; recreate re-clones the pinned base; no general route to host or internet.">
</p>

**One rig is ONE agent trust domain.** `drvpsctl` is a single trust domain — add exactly **one**
agent principal to it. Within that group the request layer is owner-scoped (S1a): every VM mutation
and guest-content verb (`create`/`destroy`/`recreate`/`exec`, detached jobs, `push`/`pull`/
`console-dump`, `snapshot`/`use`) acts only on the requester's own VMs, and result payloads default
to a private result store (each result `0600` plus a POSIX ACL granting only the requesting account;
`DR_VPS_RESULT_PRIVATE=0` is the legacy group-readable opt-out). What stays global: the read verbs
(`list`/`status`/`inspect`/`wait`/`distros`/`version`) are not peer-filtered, and the rig remains one
confinement domain at the network/hypervisor layer. **Do not co-tenant mutually-distrusting agents.**

**The agent's only capability over the rig** is submitting a validated request over the ingress
socket (`drvps-rigsubmit`, `SocketGroup=drvpsctl`). It has **no filesystem write to the spool** —
`requests/` is `drvps`-only `0700`, so it can never plant a poison entry a never-root watcher could
not reclaim. It reads back only its own result in the default private mode.

**The watcher runs as `drvps`, never root**, executes only a fixed verb whitelist, and applies the
authorization path appropriate to each verb:

- **Identity bind** — the live libvirt domain's UUID, primary disk and pinned base artifact must
  match the store row, so a verb can never hit an unrelated domain.
- **Closed-shape proof** — additionally required for guest-I/O verbs
  (`exec`/`push`/`pull`/`wait`/`console-dump`): a *positive* bound on every channel the domain could
  use to reach the host, fleet or net — `simnet`-only interfaces with port isolation, a positive
  device whitelist, no `qemu:` namespace, emulator under `/usr/`, no disk mirror/network-source/host
  path, closed `/domain` shape, all serials `pty`, egress generation fresh. Malformed XML fails
  **closed**. `console-dump` needs this tier, not merely the lifecycle one, because it returns guest
  bytes to the agent.
- **Deliberate exceptions** — `destroy` and `inspect` gate *internally* (conditionally), and `status`
  is an ungated pure store read. A raw lifecycle gate requires a live domain and would refuse exactly
  the broken or undefined VMs those verbs exist to clear and diagnose.

`exec`'s command is unrestricted precisely *because* it is confined to a disposable, egress-fenced
VM that `recreate` resets from a verified pinned base.

**Root is confined to the installer and the egress-control paths:** the one-time `dr-vps-setup`
(eval-free argv, validated privileged env, physical install path with a pre-source preflight,
`env -i` re-exec against `BASH_ENV`/`BASH_FUNC_*`, fd-based race-free create/own), the recurring
`drvps-egress` oneshot that re-applies the nft fence, the explicitly operator-invoked
`drvps-egress-approve` (the only component that opens a splice sink), and the one-time
`drvps-egress-migrate`. The agent-facing runtime — watcher, accepter, reaper — is never root.

### Explicitly **not** claimed

- **Not per-agent authorization.** Result payloads are per-owner-private by default, but the read
  verbs are not peer-uid access-controlled. A true multi-agent rig would owner-filter every verb —
  out of scope.
- **Not zero-trust guest confinement.** Confinement relies on libvirt/qemu, a root egress unit with a
  periodic re-apply, and the privileged installer. The `nft`-flush window is *bounded*, not
  eliminated: a non-root rig cannot detect a flush between ticks.
- **Not a boundary against a root attacker on the host.** The egress fence is a test-confinement
  tool.
- **SSL-bump means the rig's squid sees guest TLS to the allowlisted mirrors** — accepted for a test
  rig; the guest still GPG-verifies everything.
- **The watcher is trusted infrastructure.** It owns the state (`0700 drvps`); a hostile watcher is
  outside the model.
- **Deferred:** a broker, mutually distrusting tenants, provider-level quota/billing, and a remote
  provider. The landed service plane does already include a live-verified per-account service-VM
  quota gate.

---

## Troubleshooting

- **Watcher:** `systemctl status drvps-rigctl` · `journalctl -u drvps-rigctl` · the audit trail at
  `…/spool/audit.log` (a processed request is `received` then `ok`/`rejected`/`preempted`/
  `duplicate`, timestamped; size-rotated to `.1`. A request too malformed to yield a reqid leaves no
  audit line.)
- **`rigctl` timed out:** the envelope says whether the request was *claimed* (watcher running it or
  died mid-op) or *never claimed* (watcher down).
- **Cache:** `squid -k parse` · `squid -z` (re-init cache_dir) · `du -sh /var/spool/squid`.
- **Broken VMs:** `dr-vps list` shows `broken`; clear with `dr-vps destroy <id>` (the reaper also
  reaps expired broken VMs).
- **Stuck egress after reboot:** `systemctl status drvps-egress`.
- **Failed build:** re-run `dr-vps build <recipe>` — idempotent, fail-closed on a bad or unpinned sha.

## Testing

```bash
bats tests/
bash tests/release-gate.sh        # the canonical offline runner: bats + the python and sh suites
sudo -u drvps -H env DRVPS_LIVE=1 /opt/distro-rig-vps/tests/acceptance/live-fedora44.sh --smoke
DRVPS_LIVE=1 /opt/distro-rig-vps/tests/acceptance/live-rigctl.sh
```

`live-fedora44.sh` runs as the service user (the `-H` matters — the VM ssh key is found via `HOME`);
`live-rigctl.sh` runs as a `drvpsctl` member. See USAGE §8. The agent runs the seamed suite (no KVM);
live acceptances are operator-run. CI runs the offline gate plus `shellcheck` with documented
per-file suppressions — the exact command list is in `.github/workflows/ci.yml`.

## Layout

```text
bin/dr-vps           operator/drvps CLI
bin/dr-vps-setup     privileged one-time installer (+ --reapply-egress, --uninstall)
bin/rigctl           agent-side client (socket submit + result read; no sudo/KVM)
bin/drvps-rigsubmit  ingress accepter launcher (socket-activated, runs as drvps)
bin/drvps-rigctl     watcher launcher (systemd, runs as drvps)
bin/drvps-rigreaper  TTL reaper (timer, runs as drvps)
bin/drvps-top        read-only dashboard: member viewer / -operator (bash TUI) / -publish (unit)
bin/drvps-egress-approve   root operator: review + YES-gated open of a splice destination
bin/drvps-egress-migrate   operator one-shot: egress request store v1 -> v2 migration
bin/drvps-skill-install    install the drvps agent skills pack (self-documentation)
tools/drvps-update.sh      operator: update an installed rig to a git ref (state preserved)
src/dr_vps_api.sh    the LOCKED dr_vps_* signature + seam contract
src/dr_vps_*.sh      identity store doctor image storage net domain gate remote reaper egress
src/drvps_rigctl.py  the watcher (privilege gateway: decide() + event loop; egress dispatch)
src/drvps_rigsubmit.py  the ingress accepter (the ONLY agent write path into the spool)
etc/recipes/         per-distro golden recipes (family-keyed)
etc/fleet.json       egress inventory + mirror/splice allowlist (config)
tests/               seamed suite (24 bats suites) + acceptance/ + dogfood/ + container e2e
tools/               drvps-top feed/publish/view + egress model/req/member/layout + maintainer utils
media/               share kit: the recorded demo, the diagrams, and the tools that generate them
handout/             consumer-facing copies of the agent + orchestrator guides (drift-tested)
share/skills/        the drvps agent skills pack (installed by bin/drvps-skill-install)
share/agent-context/ the vendor-neutral agent domain pack: DOMAIN.md + MEMORY.example.md (drift-tested)
.github/workflows/   CI (offline suite + shellcheck, no KVM needed)
.github/             issue + pull-request templates, dependabot (actions only)
docs/                runbooks, agent/orchestrator guides, design docs, provenance
README.md .gitignore this front door; the repository ignore rules
CONTRIBUTING.md CODE_OF_CONDUCT.md   how to contribute; Contributor Covenant 2.1
VERSION  LICENSE     the version string; the GPL-3.0-or-later text
CONCEPT.md CONCEPT-FORK.md CONCEPT-OBSERVABILITY.md CONCEPT-VM-CONTRACT.md SPEC-DIAG.md
STATUS.md USAGE.md CHANGELOG.md SECURITY.md TODO.md        see the documentation map below
LESSONS-LEARNED.md LESSONS-GENERALIZED.md                  engineering retrospectives
```

## Documentation map

| Document | What it is |
|---|---|
| **This README** | the front door: what it is, the boundary, quickstart |
| [`CONCEPT.md`](CONCEPT.md) | authoritative design + security model |
| [`STATUS.md`](STATUS.md) | **authoritative** per-subsystem verification, trust boundaries, deferrals |
| [`USAGE.md`](USAGE.md) | install / operate / drive-as-agent / troubleshoot, in depth |
| [`CHANGELOG.md`](CHANGELOG.md) | the release record |
| [`docs/AGENT-GUIDE.md`](docs/AGENT-GUIDE.md) | the drift-tested complete `rigctl` reference |
| [`docs/ORCHESTRATOR-GUIDE.md`](docs/ORCHESTRATOR-GUIDE.md) | service-plane contract for a long-lived consumer |
| [`share/agent-context/drvps/DOMAIN.md`](share/agent-context/drvps/DOMAIN.md) | compact orientation for persistent-memory agents; `MEMORY.example.md` beside it is the pointer to copy |
| [`docs/INSTALL-RUNBOOK.md`](docs/INSTALL-RUNBOOK.md) | first install on a real host, step by step |
| [`CONCEPT-OBSERVABILITY.md`](CONCEPT-OBSERVABILITY.md) | console capture + the `inspect` contract |
| [`CONCEPT-VM-CONTRACT.md`](CONCEPT-VM-CONTRACT.md) | the VM lifecycle/console contract |
| [`media/README.md`](media/README.md) | the share kit and how every asset was produced |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | how to contribute, and the rules that are easy to trip over |
| [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) | Contributor Covenant 2.1 |
| [`SECURITY.md`](SECURITY.md) | private vulnerability reporting + scope guidance |
| [`TODO.md`](TODO.md) | UX/quality backlog |

## License, author, provenance

Copyright (c) 2026 **Alexander Shafir** <<alexander@shafir.info>> — <https://www.shafir.info>.
Licensed under the **GNU GPL v3 or later** ([LICENSE](LICENSE)): you may use, study, modify and
redistribute this software; if you distribute it (modified or not) you must keep the copyright
notices and provide the source under the same license — derivatives stay open.

Developed with AI assistance (**Claude**, Anthropic) through a documented CONCEPT → PLAN →
implement → external adversarial review workflow. Release claims are backed by the offline,
container and live-KVM gates described in [STATUS.md](STATUS.md). The tree is clean-room first-party work — no vendored
third-party code; the derivation audit is in [`docs/PROVENANCE.md`](docs/PROVENANCE.md).

## Sponsor

Development of this project is sponsored by **[Soroban™](https://soroban.ua/)** — the Soroban school
of mental arithmetic (Ukraine, with international branches).
