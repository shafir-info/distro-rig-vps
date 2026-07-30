# media/ — share kit

Presentation assets for the root [README.md](../README.md), the GitHub social preview, and
release posts, together with the tools that produce them. **Nothing here is part of the runtime** —
no installer, unit, or code path reads this directory. It exists so the project can be explained
and shared without anyone paraphrasing (and therefore drifting from) `CONCEPT.md` and `STATUS.md`.

## What each asset is

| Asset | How it is produced |
|---|---|
| `demo.cast` | A scripted live run, recorded **inside a disposable rig running in a VM** (see Provenance below). The commands execute for real and the narration lines are emitted by `record-demo.sh`; command output is never substituted or hand-edited. |
| `demo.gif`, `demo-still.png` | Rendered from `demo.cast` by `cast2gif.py`. The terminal area is drawn from the cast; the renderer adds static window chrome and a title bar, but cannot add, reorder or invent terminal output. |
| `architecture.svg`, `boundary-card.svg`, `social-preview.svg/.png` | Drawn by `make-cards.py`. Card text is hardcoded in that script and cross-checked by hand against the core documents, so it can drift; the script's docstring names its sources. |
| `project-summary.txt` | Ready-to-copy descriptions in three lengths, plus the explicit non-goals. |

### What the GIF changes about the recording

The cast is raw. The GIF preserves output order and content, and applies only timing transforms:

- gaps longer than **1.2 s** are clamped to 1.2 s (asciinema's `idle_time_limit` is metadata for its
  *player*; the recorded deltas are raw, so the renderer applies the cap);
- output events less than **80 ms** apart are merged into one frame;
- every frame is held at least **50 ms**;
- the final state gets its normal capped hold of up to **1.2 s**, then an additional **3 s** tail
  hold (so it rests on screen for up to 4.2 s).

Nothing is cut, reordered or re-typed. `cast2text.py` prints the full transcript plus the real
recorded wall time, so any of this can be checked.

## Assets

| File | Use |
|---|---|
| `demo.gif` | README hero: host boundary → guest root → a systemd unit PID 1 runs → no internet → wreck the OS → recreate → clean. |
| `demo-still.png` | Static fallback; the final frame of the same run. |
| `demo.cast` | The source recording. Replay with `asciinema play media/demo.cast`. |
| `architecture.svg` | Three planes: agent / host control / guest, and where authority stops. |
| `boundary-card.svg` | Host privileges versus guest privileges, side by side. |
| `social-preview.png` | 1280×640. Upload under **Settings → General → Social preview**. |
| `project-summary.txt` | About field, topics, taglines, 20/50/100-word blurbs, non-goals. |

## Tools

| Script | What it does |
|---|---|
| `record-demo.sh` | Runs the proof loop against a live rig, for `asciinema` to capture. |
| `record-demo-nested.sh` | Builds a throwaway rig inside a VM and records the loop there. This produced the shipped `demo.cast`. |
| `make-media.sh` | Regenerates every derived asset from its current source, in one step. Refuses to render a cast that fails the lint. |
| `verify-cast.py` | Partial lint: rejects rendered non-zero exits, missing configured output markers, common path leaks, and identifiers of the account running the lint. Transcript review is still required. |
| `cast2text.py` | Replays a cast as plain text, for reading it yourself. |
| `cast2gif.py` | Renders a cast to an animated GIF and a static PNG still. |
| `make-cards.py` | Generates the three SVG cards. |

## Provenance of the shipped recording

`demo.cast` was **not** recorded on a bare-metal rig. It was recorded inside a disposable L1 guest
running its own complete drvps installation, driven by a purpose-made unprivileged account: its
ordinary primary group plus `drvpsctl` and `drvpsvc`, with no `wheel`, `kvm`, `libvirt` or
unrelated supplementary membership. `record-demo-nested.sh` builds that L1 and records in it,
end to end.

The reason is that a capture is published as pixels: a GIF renders the recorder's username, home
directory and unrelated group memberships into an image where no grep, CI content check or
`strings` can reach them. Recording in a purpose-built environment removes that class of leak by
construction rather than by remembering to scope each command.

**What this does not change.** The nested layer alters build inputs and timing, not the
agent -> socket -> never-root watcher -> libvirt authority path the recording shows. Same code,
same installer, same `rigctl`, same gate, same boundary.

**What differs:**

- The inner golden is built from a **packages-stripped variant** of `fedora44.json`. A fenced L1
  cannot give the bake appliance mirror egress, so the bake takes the CA-only `--no-network` path.
  Its `artifact_id` therefore differs from a golden built by the stock recipe, and `tmux` is absent.
  Nothing the demo does depends on either.
- The nested install renumbers the inner bridge to `10.199.0.1` so it cannot collide with the
  outer rig's, lowers the capacity and bake free-space floors for a small L1, and makes the Ubuntu
  kernel readable to the non-root libguestfs builder. These affect nested build and admission
  mechanics, not the authority path shown.
- Nested L2 boots are slower than bare metal. The GIF's idle-clamping hides most of it.
- A nested rig's inner cache has no upstream parent, so package installs inside the L2 do not work.
  That is why the demo proves systemd with a hand-written unit rather than `dnf install`, and why
  the package-cache story lives in the root README rather than in the GIF.

## Regenerating

### 1. Record (only when the loop itself changes)

To reproduce the **shipped** recording — a rig inside a VM, so the capture carries no operator
identity. Needs an outer rig (unprivileged `drvpsctl` account, a `ubuntu26` golden, nested KVM).
It builds the L1, installs drvps in it, bakes the inner golden, records, pulls the cast out, and
fails the run if the lint does not pass:

```
work=$(mktemp -d) &&
DRVPS_NESTED_WORK="$work" media/record-demo-nested.sh &&
install -m 0644 "$work/demo-nested.cast" media/demo.cast &&
media/make-media.sh
```

    The recorder writes into its work directory and does NOT install the result. That is
    deliberate: a resumed run can produce a valid but stale cast, so promoting one to the shipped
    artifact is an explicit step. `make-media.sh` reads `media/demo.cast`, so skipping the
    `install` would re-render the previous recording while every command still reports success.

    A FRESH work directory is mandatory for a publication recording. The script resumes: given an
    existing work directory it reuses that L1, skips the install if `/opt/distro-rig-vps` is
    present, and skips the golden build if a matching distro is already registered -- without
    checking either against the current tree. Reuse is for debugging a failed run, not for
    producing an artifact.

To record against a rig you already have — simpler, and what you want when checking your own
install. One throwaway VM with a 1 h TTL, destroyed on completion; no sudo, only `drvpsctl`
membership and a registered `fedora44` golden:

```
asciinema rec -i 2 --overwrite --window-size 100x30 -c "bash media/record-demo.sh" media/demo.cast
```

    `--window-size` is asciinema 3.x. On 2.x the geometry flags are `--cols 100 --rows 30`.

    Run it from the repository root with these relative paths. asciinema stores the invocation
    string verbatim in the cast header, so an absolute path would publish the recorder's home
    directory and username.

    This path proves only that `sudo -n true` did not succeed; it cannot prove the recorder has
    no sudo policy, because sudo's refusal text does not distinguish that from password-gated or
    command-specific policy. The publication workflow establishes it separately: before recording,
    it asks sudo directly, as root, whether the purpose-made account has any permitted commands,
    and refuses to record if it does.

### 2. Regenerate everything else

```
media/make-media.sh
```

Lints the cast, then rebuilds the GIF, the still, the three cards and the social-preview PNG. It
refuses to render a cast that fails those configured checks; a passing lint does not replace
reading the transcript.

Regenerate all of it rather than the assets you think changed — deciding scope by hand is how a
GIF and its cast end up coming from two different recordings. Card SVG generation is
byte-deterministic; raster bytes are deterministic only for a fixed font and toolchain (Pillow for
the render, gifsicle for the GIF, rsvg for the PNG). Only the live recording's *content*
necessarily varies.

Read the transcript yourself too — the lint checks the beats it knows about, not whether the run
*reads* well:

```
python3 media/cast2text.py media/demo.cast
```

### Requirements

Commands and modules: `asciinema`, `gifsicle`, `rsvg-convert`, Python 3, Pillow, and a DejaVu Sans
Mono or Liberation Mono TTF (`cast2gif.py` searches for both).

| Distro | Packages |
|---|---|
| Fedora / RHEL | `asciinema gifsicle librsvg2-tools python3-pillow dejavu-sans-mono-fonts` |
| Debian / Ubuntu | `asciinema gifsicle librsvg2-bin python3-pil fonts-dejavu-core` |

## Rules for changing these

- **Re-record rather than edit.** If the loop changes, re-record the shipped cast with the
  fresh-work `record-demo-nested.sh` workflow above; the `asciinema` wrapper is for recording
  against a rig you already have. Never hand-edit
  a `.cast` — its value is that it is a transcript of something that happened.
- **Read the transcript before publishing the GIF.** A demo is a claim; verify each beat landed.
- **Check the recording for host identifiers.** A cast captures a real session on a real machine,
  and the GIF renders that text as pixels — where no grep, and no CI content check, can see it.
  Scan both the transcript and the cast header for the recorder's username, home directory, and
  any group memberships unrelated to the rig:

      python3 media/cast2text.py media/demo.cast | grep -niE '<your-user>|/home/'
      head -1 media/demo.cast

  `record-demo.sh` probes only the groups the proof needs, rather than printing `id -nG`, for
  exactly this reason.
- **A card claim must exist in a core doc first.** Card text is hardcoded, so when `STATUS.md`
  changes a subsystem, `make-cards.py` and `project-summary.txt` change in the same pass.
- **State the boundary with the claim.** "Root for the agent" is only true alongside "not the host";
  never ship the first half alone. The fence default is the package cache *plus* the configured
  mock ports, and an operator may approve further splice destinations.
- **No unmeasured performance numbers.** The demo shows the loop completing; it does not assert a
  reset time. Publish a figure only with a measurement behind it.
