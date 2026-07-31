#!/usr/bin/env python3
"""Generate the distro-rig-vps share-kit cards as self-contained SVG.

    python3 media/make-cards.py            # writes media/*.svg
    rsvg-convert -w 1280 -h 640 media/social-preview.svg -o media/social-preview.png

Card text is hardcoded here rather than derived from the core documents, so it can drift.
Re-read these strings whenever CONCEPT.md or STATUS.md changes. Sources:
  - planes / never-root watcher / per-verb authorization .... CONCEPT.md  1, 5, 6, 7
  - fence layers, default allowlist, ~120s re-apply ......... CONCEPT.md  4
  - verification levels ..................................... STATUS.md  "Verification status"
The fence default is the package cache plus the configured mock ports, and an operator may
approve further splice destinations; the cards must say so.
Cards are opaque dark so they read the same on GitHub's light and dark themes.
"""
import pathlib

OUT = pathlib.Path(__file__).resolve().parent
MONO = "ui-monospace,'DejaVu Sans Mono','Liberation Mono','Courier New',monospace"

BG      = "#0b0f14"   # canvas
PANEL   = "#111820"   # plane fill
EDGE    = "#243040"   # plane stroke
FG      = "#e6edf3"   # primary text
DIM     = "#8b949e"   # secondary text
AGENT   = "#f0883e"   # agent plane   (constrained)
CONTROL = "#58a6ff"   # control plane (mediated)
GUEST   = "#3fb950"   # guest plane   (root, disposable)
DANGER  = "#f85149"


def esc(s):
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def text(x, y, s, size=15, fill=FG, weight="normal", anchor="start", opacity=1.0):
    return (f'<text x="{x}" y="{y}" font-family="{MONO}" font-size="{size}" '
            f'fill="{fill}" font-weight="{weight}" text-anchor="{anchor}" '
            f'opacity="{opacity}" xml:space="preserve">{esc(s)}</text>')


def rect(x, y, w, h, fill=PANEL, stroke=EDGE, rx=10, sw=1.5, dash=None):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" '
            f'fill="{fill}" stroke="{stroke}" stroke-width="{sw}"{d}/>')


def arrow(x, y1, y2, color=CONTROL):
    return (f'<line x1="{x}" y1="{y1}" x2="{x}" y2="{y2 - 12}" stroke="{color}" '
            f'stroke-width="2"/>'
            f'<path d="M{x - 6},{y2 - 12} L{x + 6},{y2 - 12} L{x},{y2} Z" fill="{color}"/>')


def svg(w, h, body, title):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
            f'viewBox="0 0 {w} {h}" role="img" aria-label="{esc(title)}">'
            f'<title>{esc(title)}</title>'
            f'<rect width="{w}" height="{h}" fill="{BG}"/>{body}</svg>')


# ------------------------------------------------------------------ architecture
def architecture():
    W, H = 1020, 700
    L, RW = 60, 900
    b = []

    b.append(text(L, 46, "distro-rig-vps", 26, FG, "bold"))
    b.append(text(L, 72, "where the authority actually stops", 15, DIM))

    # --- agent plane
    y = 100
    b.append(rect(L, y, RW, 92, stroke=AGENT))
    b.append(f'<rect x="{L}" y="{y}" width="5" height="92" rx="2" fill="{AGENT}"/>')
    b.append(text(L + 24, y + 32, "AGENT PLANE", 13, AGENT, "bold"))
    b.append(text(L + 190, y + 32, "AI coding agent  ·  CI job  ·  test harness", 15, FG))
    b.append(text(L + 190, y + 60, "no sudo   ·   no /dev/kvm   ·   no libvirt   ·   no spool write",
                  14, DIM))
    b.append(text(L + 190, y + 80, "only rig access: drvpsctl -> the submit socket", 13, DIM))

    b.append(arrow(L + RW / 2, y + 92, y + 148, AGENT))
    b.append(text(L + RW / 2 + 16, y + 122, "rigctl  —  ONE validated request", 13, AGENT))

    # --- control plane
    y = 248
    b.append(rect(L, y, RW, 176, stroke=CONTROL))
    b.append(f'<rect x="{L}" y="{y}" width="5" height="176" rx="2" fill="{CONTROL}"/>')
    b.append(text(L + 24, y + 30, "HOST CONTROL PLANE", 13, CONTROL, "bold"))
    rows = [
        ("/run/drvps-submit.sock", "systemd socket, SocketGroup=drvpsctl"),
        ("drvps-rigsubmit", "validates, stamps the caller uid from SO_PEERCRED"),
        ("drvps-rigctl watcher", "User=drvps — NEVER root — fixed verb whitelist"),
        ("per-verb authorization", "identity bind; closed-shape proof for guest I/O"),
    ]
    for i, (a, c) in enumerate(rows):
        yy = y + 62 + i * 27
        b.append(text(L + 34, yy, a, 14, FG, "bold"))
        b.append(text(L + 268, yy, c, 13, DIM))
    b.append(text(L + 34, y + 164, "requests/ is drvps-only 0700  ·  default private mode: result 0600 + per-owner ACL",
                  12, DIM, opacity=0.85))

    b.append(arrow(L + RW / 2, y + 176, y + 232, CONTROL))
    b.append(text(L + RW / 2 + 16, y + 206, "libvirt / KVM", 13, CONTROL))

    # --- guest plane
    y = 480
    b.append(rect(L, y, RW, 132, stroke=GUEST))
    b.append(f'<rect x="{L}" y="{y}" width="5" height="132" rx="2" fill="{GUEST}"/>')
    b.append(text(L + 24, y + 30, "GUEST PLANE", 13, GUEST, "bold"))
    b.append(text(L + 190, y + 30, "disposable VM", 15, FG, "bold"))
    b.append(text(L + 190, y + 56, "ROOT  ·  real PID 1 systemd  ·  its own kernel  ·  unrestricted", 14, GUEST))
    b.append(text(L + 190, y + 80, "copy-on-write overlay on a pinned base: a golden or a snapshot", 13, DIM))
    b.append(text(L + 190, y + 102, "isolated simnet  ·  deny-by-default nftables, re-applied every ~120s", 13, DIM))
    b.append(text(L + 190, y + 122, "default reachability: the SSL-bumping package cache + configured mock ports", 13, DIM))

    b.append(text(L, 652, "Execution is unrestricted INSIDE the disposable guest.", 15, FG))
    b.append(text(L, 674, "Host-facing authority stays constrained. That asymmetry is the whole design.", 15, DIM))
    return svg(W, H, "".join(b), "distro-rig-vps architecture: agent plane, host control plane, guest plane")


# ------------------------------------------------------------------ social preview
def social():
    W, H = 1280, 640
    b = []
    b.append(f'<rect width="{W}" height="{H}" fill="{BG}"/>')
    b.append(f'<rect x="0" y="0" width="{W}" height="6" fill="{GUEST}"/>')

    b.append(text(80, 150, "distro-rig-vps", 34, DIM))
    b.append(text(80, 236, "ROOT FOR THE AGENT.", 60, FG, "bold"))
    b.append(text(80, 306, "NOT THE HOST.", 60, GUEST, "bold"))

    b.append(text(80, 372, "Disposable, real-boot Linux VMs for AI agents and destructive systems work.", 24, FG))

    facts = [
        "Real boot, PID 1 systemd, own kernel — not a container namespace",
        "The rig grants it no host sudo, no /dev/kvm, no libvirt",
        "Deny-by-default egress; packages via an SSL-bumping cache",
        "Reset = re-clone of a digest-pinned base, not a repair",
    ]
    for i, f in enumerate(facts):
        yy = 424 + i * 33
        b.append(f'<circle cx="{88}" cy="{yy - 5}" r="3.5" fill="{GUEST}"/>')
        b.append(text(106, yy, f, 19, DIM))

    b.append(text(80, 592, "self-hosted  ·  KVM / libvirt  ·  GPL-3.0-or-later", 18, DIM, opacity=0.8))
    b.append(text(W - 80, 592, "github.com/shafir-info/distro-rig-vps", 18, CONTROL, anchor="end"))
    return svg(W, H, "".join(b), "distro-rig-vps — root for the agent, not the host")


# ------------------------------------------------------------------ boundary card
def boundary():
    W, H = 1020, 330
    b = []
    b.append(text(60, 48, "One machine. Two very different privilege stories.", 20, FG, "bold"))

    cw, gap = 430, 40
    x1, x2, y = 60, 60 + 430 + gap, 78

    b.append(rect(x1, y, cw, 200, stroke=AGENT))
    b.append(text(x1 + 22, y + 34, "ON THE HOST", 13, AGENT, "bold"))
    for i, s in enumerate(["an ordinary unprivileged account",
                           "not in wheel / kvm / libvirt",
                           "/dev/kvm  — not readable",
                           "no write access to the spool",
                           "one socket, a fixed verb list"]):
        b.append(text(x1 + 22, y + 68 + i * 26, s, 15, FG if i == 0 else DIM))

    b.append(rect(x2, y, cw, 200, stroke=GUEST))
    b.append(text(x2 + 22, y + 34, "INSIDE THE GUEST", 13, GUEST, "bold"))
    for i, s in enumerate(["uid 0 — actual root",
                           "real systemd, real kernel",
                           "install, break, panic, corrupt",
                           "recreate re-clones the pinned base",
                           "no general route out; cache + mock ports"]):
        b.append(text(x2 + 22, y + 68 + i * 26, s, 15, FG if i == 0 else DIM))

    b.append(text(60, 312, "Before an agent-requested guest-I/O channel opens, the gate proves a positive, "
                           "closed shape over the live domain XML.", 13, DIM))
    return svg(W, H, "".join(b), "distro-rig-vps: host privileges versus guest privileges")


if __name__ == "__main__":
    for name, fn in (("architecture", architecture), ("social-preview", social),
                     ("boundary-card", boundary)):
        p = OUT / f"{name}.svg"
        p.write_text(fn(), encoding="utf-8")
        p.chmod(0o644)
        print(f"wrote {p}  ({p.stat().st_size} bytes)")
