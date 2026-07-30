#!/usr/bin/env bash
# Regenerate every derived asset in media/ from its current source, in one step.
#
#     media/make-media.sh
#
# Regenerate ALL of it rather than picking the assets you think changed: deciding scope by hand is
# how a GIF and its cast end up coming from two different recordings.
#
# This does NOT re-record. The cast is the one input it cannot derive:
#     media/record-demo.sh          the proof loop, for asciinema to capture
#     media/record-demo-nested.sh   builds a rig in a VM and records there (produced the shipped cast)
#
# It refuses to render a cast that fails the configured partial lint. A PASS is not publication
# approval -- read the transcript before publishing.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CAST="$HERE/demo.cast"

need() { command -v "$1" >/dev/null || { echo "missing required tool: $1" >&2; exit 1; }; }
need python3; need gifsicle; need rsvg-convert

[ -f "$CAST" ] || { echo "no $CAST -- record one first (see the header)" >&2; exit 1; }

echo "== lint the cast (a failing recording must not be rendered) =="
python3 "$HERE/verify-cast.py" "$CAST"

echo "== GIF + still =="
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
python3 "$HERE/cast2gif.py" "$CAST" "$tmp/raw.gif" "$HERE/demo-still.png"
# --colors 256 forces one global palette; without it gifsicle falls back to per-frame local
# colormaps and the file lands roughly 40% larger. Optimise the render ONCE -- re-running the
# lossy pass over an already-lossy GIF compounds the artefacts.
gifsicle -O3 --colors 256 --lossy=60 -o "$HERE/demo.gif" "$tmp/raw.gif"

echo "== cards =="
python3 "$HERE/make-cards.py"
rsvg-convert -w 1280 -h 640 "$HERE/social-preview.svg" -o "$HERE/social-preview.png"

# The generators set 0644 on their own outputs; this also covers the cast and the rsvg PNG, which
# inherit the recording account's umask (0077 -> 0600) and must be world-readable when published.
chmod 0644 "$HERE"/demo.gif "$HERE"/demo-still.png "$HERE"/*.svg "$HERE"/social-preview.png "$CAST"

echo "== result =="
for f in demo.cast demo.gif demo-still.png architecture.svg boundary-card.svg \
         social-preview.svg social-preview.png; do
  printf '  %-22s %8s\n' "$f" "$(du -h "$HERE/$f" | cut -f1)"
done
