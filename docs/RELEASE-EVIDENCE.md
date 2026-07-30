# Release evidence

What an evaluator needs before installing: which commit, which gates passed, on what, and what is
knowingly unproven. One block per release, newest first. Every line must be a fact someone ran —
if a tier was not run for a release, say "not run", never leave it out.

`STATUS.md` remains the authoritative per-subsystem table. This file is the short, per-release
answer to "should I install this one?".

## Template

Copy this for each release and fill it from an actual run.

```text
Release tag:    <tag; resolves the exact commit>
Date:           <UTC>
Evidence scope: tagged commit | pre-tag candidate tree

Offline gate:   PASS | FAIL | not run     (tests/release-gate.sh)
Container gate: PASS | FAIL | not run     (rootless podman, real squid)
Live KVM gate:  PASS | FAIL | not run     (tests/release-gate.sh --live, operator-run)

Host it was validated on:
  distribution + version
  kernel
  CPU virtualisation (vmx/svm; nested y/n)
  bare metal or nested L1

Guest goldens built and driven:
  <distro>  <artifact_id prefix>
  ...

doctor:         final result
Leaked VMs:     count after the run (expect 0)

Known SEAM / GATED areas for this release:
  <subsystem>  <why it is not LIVE>
```

## v0.3.0-beta.2

Supersedes `v0.3.0-beta.1`. Same code; the documentation defects listed under beta.1 below are
fixed here. This is the tag to cite.

```text
Release tag:    v0.3.0-beta.2
Date:           2026-07-30 UTC
Evidence scope: tagged commit

Offline host:   Fedora Linux 44, kernel 7.0.4-200.fc44.x86_64, x86_64, bare metal
                (CPU virt present; kvm nested=Y)

Offline gate:   PASS -- run on a clean extraction of the tagged commit.
                tests/release-gate.sh tier 1: PASS=47 FAIL=0 SKIP=2, exit 0.
                Includes the bats suites, the python and sh suites, shellcheck over all shipped
                bash, python ast over every shipped program, and the residue gate.

Container gate: NOT RUN (tier 2 is opt-in: --container).
Live KVM gate:  NOT RUN (tier 3 is opt-in: --live, needs KVM).
Guest goldens:  NOT BUILT or driven in this invocation -- tier 1 is offline and uses no KVM.
doctor:         NOT RUN -- requires a provisioned rig.
Leaked VMs:     NOT ASSESSED -- the live tier was not run.

Known SEAM / GATED: unchanged from beta.1 below; see STATUS.md for the authoritative table.

What this evidence does NOT establish: that the container or live-KVM tiers pass on this tag.
```

## v0.3.0-beta.1 — SUPERSEDED, do not cite

Published, and left in place: a released tag is not moved or deleted. It carries two documentation
defects found immediately after tagging, both fixed in beta.2:

- its README said the tree was "in development and untagged" -- inside the tag itself;
- this evidence file contradicted itself: the entry header claimed the tagged commit as its scope
  while the closing paragraph said tier 1 had only run on a pre-tag tree.

The gate result it recorded (tier 1, PASS=47 FAIL=0 SKIP=2) was accurate. The defects were in the
surrounding prose, not the measurement.


`VERSION` is `0.3.0`. **Evidence scope: the commit tagged `v0.3.0-beta.1`.** The offline line is
an actual run against a clean extraction of that commit; the container, live and bare-metal lines
say what was NOT run and cite `STATUS.md` for the prior evidence that exists instead. Nothing here
is inherited silently.

```text
Date:           2026-07-30 UTC
Offline host:   Fedora Linux 44, kernel 7.0.4-200.fc44.x86_64, x86_64, bare metal
                (CPU virt present; kvm nested=Y)

Offline gate:   PASS -- run 2026-07-30 on a clean extraction of the tagged commit.
                tests/release-gate.sh tier 1: PASS=47 FAIL=0 SKIP=2, exit 0.
                Includes the bats suites, the python and sh suites, shellcheck over all shipped
                bash, python ast over every shipped program, and the residue gate.

Container gate: NOT RUN in that invocation (tier 2 is opt-in: --container).
                STATUS.md records a previous green rootless-podman e2e on 4 host families
                (fedora, rocky9, ubuntu, debian) with a real squid. That is prior evidence,
                not a result of this run.

Live KVM gate:  NOT RUN in that invocation (tier 3 is opt-in: --live, needs KVM).
                STATUS.md records the 0.3.0 nested L1 bar passing agent-driven over rigctl
                (2026-07-16) for all five goldens (fedora44, centos9/el9, ubuntu22/24/26).
                A verbatim operator `tests/release-gate.sh --live` run on the rig host
                remains an operator step and has NOT been done for this tag.

Guest goldens:  NOT BUILT or driven in this invocation -- tier 1 is offline and uses no KVM.
doctor:         NOT RUN -- requires a provisioned rig.
Leaked VMs:     NOT ASSESSED -- the live tier was not run.

Bare metal:     0.2.0 was live-deployed on Fedora 44 (STATUS.md). Ubuntu 26.04 is additionally
                in real-host use, operator-reported but NOT a recorded run -- see the note in
                STATUS.md. 0.3.0 has no recorded bare-metal deploy.

Known SEAM / GATED for 0.3.0 (see STATUS.md for the full table):
  drvps-top dashboard        SEAM -- live publisher/viewer run pending
  DR-2 firewalld interop     SEAM -- installer-automated; real firewalld-host run pending
  zypper / apk golden builds SEAM -- family profiles offline-tested, live acceptance pending
  egress SPLICE              WIRED, container-verified; bare-metal run pending; OFF by default
  S6 keep-secrets restore    LIVE but GATED off by default

What this evidence does NOT establish: that the container or live-KVM tiers pass on this tag.
Tier 1 passed on a clean extraction of the tagged commit; tiers 2 and 3 were not run for this tag.
Prior container and nested-KVM results are historical subsystem evidence in `STATUS.md`, not
release-gate results for `v0.3.0-beta.1`. For any later release, follow the
procedure below: the gates must run on the final commit, and the resolved SHA belongs in the
release notes rather than in this file. A beta tag is the honest shape for exactly that reason.
```

## Cutting a release

1. Prepare the release entry with the intended tag, the host, and the candidate-run results.
2. Make the final commit.
3. Run the required gates on that clean HEAD.
4. If any recorded result differs from step 1, update the entry, commit, and repeat step 3.
5. After a matching pass, change nothing and tag that exact HEAD.
6. Record the tag-resolved SHA in the release notes, **not** in this tracked file.

Two reasons for that shape. Running the gates before the final commit records a result for a tree
nobody can retrieve. And writing the resolved SHA into a tracked file cannot work: adding it
changes the commit, and therefore the SHA — the tag resolves the commit, so the release notes are
where that identity belongs.

A beta tag is the honest shape while any mandatory tier is still an operator step: it gives an
evaluator a fixed commit that matches the documentation and media, without claiming more than the
gates have shown.
