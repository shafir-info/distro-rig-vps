#!/usr/bin/env python3
"""Replay an asciinema cast (v2 or v3) as plain text.

    python3 media/cast2text.py media/demo.cast

Run this on a recording before publishing it. A demo is a claim: where a step asserts it
broke something, the transcript has to show the failure. A GIF hides a step that silently
did nothing; plain text does not.

Exits non-zero if the cast has no output events, so it can gate a build.
"""
import json
import pathlib
import re
import sys

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")


def replay(path):
    lines = [ln for ln in pathlib.Path(path).read_text(encoding="utf-8",
                                                       errors="replace").splitlines() if ln.strip()]
    if not lines:
        raise SystemExit(f"{path}: empty cast")
    header = json.loads(lines[0])
    ver = header.get("version", 2)
    term = header.get("term") or {}
    cols = term.get("cols", header.get("width", 80))
    rows = term.get("rows", header.get("height", 24))

    out, t, n = [], 0.0, 0
    for ln in lines[1:]:
        try:
            ev = json.loads(ln)
        except json.JSONDecodeError:
            continue
        if not isinstance(ev, list) or len(ev) < 3:
            continue
        t = t + float(ev[0]) if ver >= 3 else float(ev[0])
        if ev[1] == "o":
            out.append(ev[2])
            n += 1
    if not n:
        raise SystemExit(f"{path}: no output events")

    print(f"# cast: {path}")
    print(f"# asciicast v{ver}  {cols}x{rows}  {n} output events  {t:.1f}s recorded wall time")
    print(f"# title: {header.get('title', '(none)')}")
    print("# " + "-" * 70)
    print(ANSI.sub("", "".join(out)))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: cast2text.py <file.cast>")
    replay(sys.argv[1])
