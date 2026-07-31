# Contributing

Thanks for looking. This is a small, single-maintainer project that installs a privileged host
component and hands an unprivileged account root inside disposable VMs, so the contribution rules
are stricter than a typical utility's. Read this before opening a pull request — it will save you
rework.

By participating you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).

## Do NOT open a public issue for a security problem

Use GitHub's private vulnerability reporting (Security tab), or email the address in
[SECURITY.md](SECURITY.md). That file also states the trust model reports are triaged against:
one rig is one agent trust domain, the watcher is trusted infrastructure, and the egress fence is
test confinement rather than a boundary against a host root.

## Where things are

| Document | Authority |
|---|---|
| [`CONCEPT.md`](CONCEPT.md) | the design and security model. On any disagreement with older records, the **code** wins. |
| [`STATUS.md`](STATUS.md) | **authoritative** for what is verified. LIVE / SEAM / GATED per subsystem, plus every deferral. |
| [`USAGE.md`](USAGE.md) | install, operate, drive-as-agent, troubleshoot. |
| [`docs/AGENT-GUIDE.md`](docs/AGENT-GUIDE.md) | the `rigctl` surface, kept code-true by `tests/agent-guide.bats`. |
| [`docs/RELEASE-EVIDENCE.md`](docs/RELEASE-EVIDENCE.md) | per release: which gates ran, on what host, what is unproven. |

## Before you send a pull request

**Run the offline gate.** It is the canonical check and needs no KVM:

```
bash tests/release-gate.sh
```

It runs all bats suites, the classified offline python and shell suites, shellcheck over the
runtime bash files the gate enumerates, a python ast pass over `bin/`, `src/` and `tools/`, and the
residue check. CI runs the same offline gate. Run it from a clean tree — an
untracked test file in your working directory changes the count and gives you a result the commit
cannot reproduce.

**Match the surrounding code.** Preserve each file's existing error model: the core entry points
and the release gate use `set -uo pipefail`; some standalone scripts use `set -euo pipefail`.
Keep expansions quoted, and make shellcheck pass with only the documented per-file suppressions.
Files that are ASCII-only today stay ASCII-only; unicode is fine in prose, and in the `media/`
generators where it is deliberate rendered text.

**Confirm the build you are testing is the one you changed.** Before claiming live evidence,
reinstall or restart the affected component and check that `dr-vps version` or `rigctl version`
reports the changed build.

## Rules that are easy to trip over

- **Verification claims are evidence, not adjectives.** Mark a subsystem LIVE only when a real-KVM
  run proves it. Without that evidence, keep whatever status the repository supports: SEAM for
  offline-suite verification, GATED for behaviour that is built and tested but disabled by default,
  or the documented deferred / not-built state. Do not promote a row in `STATUS.md` because the code
  looks right.
- **Documentation reconciles to code, not the reverse.** If a document disagrees with behaviour,
  reproduce the behaviour first, then fix whichever side is actually wrong, at its own layer.
- **State a security claim with its boundary in the same sentence.** "Root for the agent" is only
  true alongside "not the host". The project deliberately does not claim a zero-trust or
  multi-tenant boundary, and no wording should imply one.
- **A test that passes with the bug present proves nothing.** New behaviour wants a failing test
  first.
- **Live acceptance tests run only on a disposable rig.** Acceptance and dogfood tests that touch
  real VMs belong behind `DRVPS_LIVE=1` and are operator-run, never something CI does. The media
  recorders also create real VMs but are separately invoked presentation tools, not tests — see
  [`media/README.md`](media/README.md).

## Changing the media kit

`media/` is documentation, not runtime — nothing in the installed product reads it. It has its own
rules in [`media/README.md`](media/README.md); the two that matter most:

- **Re-record rather than edit.** A hand-edited `.cast` stops being evidence of anything.
- **Gate a recording before rendering it**: `python3 media/verify-cast.py media/demo.cast`, then
  read the transcript yourself. The lint is partial by design and says so.

Regenerate every derived asset in one step with `media/make-media.sh`. Picking assets by hand is
how a GIF and its cast end up from different recordings.

## Pull request expectations

Small and focused beats large and sweeping. Say what you changed and why, and what you ran to
convince yourself. If a change is deliberately partial, say so in the PR rather than leaving it to
be discovered — a known gap stated up front is fine, a silent one is not.

Response times are best-effort: this is one person's project.
