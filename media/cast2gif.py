#!/usr/bin/env python3
"""Render an asciinema cast (v2 or v3) to an animated GIF + a static PNG still.

    python3 media/cast2gif.py media/demo.cast media/demo.gif
    gifsicle -O3 --lossy=60 -o media/demo.gif media/demo.gif      # optional shrink

Deliberately dependency-light: PIL only, so the whole share kit regenerates from the
recorded cast with no Go/Node toolchain. It implements just enough of a terminal to
replay a recorded shell session: SGR colour (incl. 256-colour), cursor motion, erase,
newline scrolling. It does NOT emulate alternate screens or full curses apps.

The cast is the source of truth for the terminal area. This script adds static window
chrome and a title bar, but cannot add, reorder or invent terminal output.
"""
import json
import re
import sys
import pathlib
from PIL import Image, ImageDraw, ImageFont

FONT_CANDIDATES = [
    "/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
    "/usr/share/fonts/dejavu/DejaVuSansMono.ttf",
    "/usr/share/fonts/liberation-mono/LiberationMono-Regular.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
]
FONT_BOLD_CANDIDATES = [
    "/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf",
    "/usr/share/fonts/dejavu/DejaVuSansMono-Bold.ttf",
    "/usr/share/fonts/liberation-mono/LiberationMono-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf",
]

FONT_SIZE = 13
PAD = 14
BG = (11, 15, 20)
FG = (230, 237, 243)
TITLEBAR = 26
MAX_FRAME_DELAY = 1.2      # seconds. asciinema stores idle_time_limit as metadata for its
                           # PLAYER; the recorded deltas are raw, so the cap is applied here.
MIN_FRAME_DELAY = 0.05
COALESCE = 0.08            # merge output events closer than this into one frame


def build_palette():
    p = [(0, 0, 0), (205, 49, 49), (13, 188, 121), (229, 229, 16),
         (36, 114, 200), (188, 63, 188), (17, 168, 205), (229, 229, 229),
         (102, 102, 102), (241, 76, 76), (35, 209, 139), (245, 245, 67),
         (59, 142, 234), (214, 112, 214), (41, 184, 219), (255, 255, 255)]
    lv = [0, 95, 135, 175, 215, 255]
    for r in lv:
        for g in lv:
            for b in lv:
                p.append((r, g, b))
    for i in range(24):
        v = 8 + i * 10
        p.append((v, v, v))
    return p


PALETTE = build_palette()
CSI = re.compile(r"\x1b\[([0-9;?]*)([A-Za-z])")
OSC = re.compile(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")


class Screen:
    """A minimal fixed-size character grid with SGR attributes."""

    def __init__(self, cols, rows):
        self.cols, self.rows = cols, rows
        self.clear_all()

    def clear_all(self):
        self.cells = [[(" ", FG, False) for _ in range(self.cols)] for _ in range(self.rows)]
        self.cx = self.cy = 0
        self.fg, self.bold = FG, False

    def _scroll(self):
        self.cells.pop(0)
        self.cells.append([(" ", FG, False) for _ in range(self.cols)])
        self.cy = self.rows - 1

    def put(self, ch):
        if self.cx >= self.cols:
            self.cx = 0
            self.cy += 1
        if self.cy >= self.rows:
            self._scroll()
        self.cells[self.cy][self.cx] = (ch, self.fg, self.bold)
        self.cx += 1

    def newline(self):
        self.cy += 1
        if self.cy >= self.rows:
            self._scroll()

    def sgr(self, params):
        ps = [int(x) for x in params.split(";") if x != ""] or [0]
        i = 0
        while i < len(ps):
            v = ps[i]
            if v == 0:
                self.fg, self.bold = FG, False
            elif v == 1:
                self.bold = True
            elif v == 22:
                self.bold = False
            elif 30 <= v <= 37:
                self.fg = PALETTE[v - 30]
            elif 90 <= v <= 97:
                self.fg = PALETTE[v - 90 + 8]
            elif v == 39:
                self.fg = FG
            elif v == 38 and i + 2 < len(ps) and ps[i + 1] == 5:
                self.fg = PALETTE[ps[i + 2] % 256]
                i += 2
            elif v == 38 and i + 4 < len(ps) and ps[i + 1] == 2:
                self.fg = (ps[i + 2], ps[i + 3], ps[i + 4])
                i += 4
            i += 1

    def erase_line(self, mode):
        if mode == 0:
            rng = range(self.cx, self.cols)
        elif mode == 1:
            rng = range(0, min(self.cx + 1, self.cols))
        else:
            rng = range(self.cols)
        for x in rng:
            self.cells[self.cy][x] = (" ", FG, False)

    def erase_display(self, mode):
        if mode == 2 or mode == 3:
            for y in range(self.rows):
                for x in range(self.cols):
                    self.cells[y][x] = (" ", FG, False)
            if mode == 2:
                self.cx = self.cy = 0
        elif mode == 0:
            self.erase_line(0)
            for y in range(self.cy + 1, self.rows):
                for x in range(self.cols):
                    self.cells[y][x] = (" ", FG, False)

    def feed(self, data):
        data = OSC.sub("", data)
        i, n = 0, len(data)
        while i < n:
            ch = data[i]
            if ch == "\x1b":
                m = CSI.match(data, i)
                if m:
                    p, final = m.group(1), m.group(2)
                    if final == "m":
                        self.sgr(p)
                    elif final == "K":
                        self.erase_line(int(p or 0))
                    elif final == "J":
                        self.erase_display(int(p or 0))
                    elif final in "Hf":
                        a = [int(x) for x in p.split(";") if x] or [1, 1]
                        while len(a) < 2:
                            a.append(1)
                        self.cy = max(0, min(self.rows - 1, a[0] - 1))
                        self.cx = max(0, min(self.cols - 1, a[1] - 1))
                    elif final == "A":
                        self.cy = max(0, self.cy - int(p or 1))
                    elif final == "B":
                        self.cy = min(self.rows - 1, self.cy + int(p or 1))
                    elif final == "C":
                        self.cx = min(self.cols - 1, self.cx + int(p or 1))
                    elif final == "D":
                        self.cx = max(0, self.cx - int(p or 1))
                    elif final == "G":
                        self.cx = max(0, min(self.cols - 1, int(p or 1) - 1))
                    i = m.end()
                    continue
                i += 2          # unknown/short escape: skip ESC + next byte
                continue
            if ch == "\n":
                self.newline()
            elif ch == "\r":
                self.cx = 0
            elif ch == "\b":
                self.cx = max(0, self.cx - 1)
            elif ch == "\t":
                self.cx = min(self.cols - 1, (self.cx // 8 + 1) * 8)
            elif ch >= " ":
                self.put(ch)
            i += 1


def load_font(cands, size):
    for p in cands:
        if pathlib.Path(p).exists():
            return ImageFont.truetype(p, size)
    raise SystemExit("no monospace TTF found; install dejavu-sans-mono-fonts")


def read_cast(path):
    """Return (cols, rows, [(abs_time, data), ...]) for asciicast v2 or v3."""
    lines = [ln for ln in pathlib.Path(path).read_text(encoding="utf-8",
                                                       errors="replace").splitlines() if ln.strip()]
    header = json.loads(lines[0])
    ver = header.get("version", 2)
    if "term" in header:                      # v3
        cols = header["term"].get("cols", 80)
        rows = header["term"].get("rows", 24)
    else:                                     # v2
        cols, rows = header.get("width", 80), header.get("height", 24)
    events, t = [], 0.0
    for ln in lines[1:]:
        try:
            ev = json.loads(ln)
        except json.JSONDecodeError:
            continue
        if not isinstance(ev, list) or len(ev) < 3:
            continue
        stamp, kind, data = ev[0], ev[1], ev[2]
        t = t + float(stamp) if ver >= 3 else float(stamp)
        if kind == "o":
            events.append((t, data))
    return cols, rows, events


def render(cast_path, gif_path, still_path=None, speed=1.0):
    cols, rows, events = read_cast(cast_path)
    if not events:
        raise SystemExit(f"{cast_path}: no output events")

    font = load_font(FONT_CANDIDATES, FONT_SIZE)
    fontb = load_font(FONT_BOLD_CANDIDATES, FONT_SIZE)
    bb = font.getbbox("M")
    cw = font.getlength("M")
    ch = int((bb[3] - bb[1]) * 1.62) or FONT_SIZE + 5
    W = int(cw * cols) + PAD * 2
    H = ch * rows + PAD * 2 + TITLEBAR

    screen = Screen(cols, rows)

    def draw_frame():
        img = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(img)
        d.rectangle([0, 0, W, TITLEBAR], fill=(21, 27, 35))
        for i, c in enumerate([(255, 95, 86), (255, 189, 46), (39, 201, 63)]):
            d.ellipse([PAD + i * 18, 9, PAD + i * 18 + 9, 18], fill=c)
        d.text((W // 2, 7), "rigctl — unprivileged agent", font=font,
               fill=(120, 132, 147), anchor="ma")
        for y in range(rows):
            row = screen.cells[y]
            x = 0
            while x < cols:
                chx, color, bold = row[x]
                run = chx
                x2 = x + 1
                while x2 < cols and row[x2][1] == color and row[x2][2] == bold:
                    run += row[x2][0]
                    x2 += 1
                if run.strip():
                    d.text((PAD + x * cw, TITLEBAR + PAD + y * ch), run,
                           font=(fontb if bold else font), fill=color)
                x = x2
        return img

    frames, delays = [], []
    n = len(events)
    for idx, (t, data) in enumerate(events):
        screen.feed(data)
        nxt = events[idx + 1][0] if idx + 1 < n else t + 1.6
        gap = (nxt - t) / speed
        if gap < COALESCE and idx + 1 < n:
            continue                                  # merge into the next frame
        frames.append(draw_frame())
        delays.append(max(MIN_FRAME_DELAY, min(MAX_FRAME_DELAY, gap)))

    frames.append(draw_frame())
    delays.append(3.0)                                # hold the final state

    if still_path:
        frames[-1].save(still_path)
        pathlib.Path(still_path).chmod(0o644)

    frames[0].save(gif_path, save_all=True, append_images=frames[1:],
                   duration=[int(d * 1000) for d in delays], loop=0,
                   optimize=True, disposal=1)
    pathlib.Path(gif_path).chmod(0o644)
    total = sum(delays)
    print(f"{gif_path}: {len(frames)} frames, {total:.1f}s, {W}x{H}, "
          f"{pathlib.Path(gif_path).stat().st_size/1024:.0f} KiB")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    still = sys.argv[3] if len(sys.argv) > 3 else None
    spd = float(sys.argv[4]) if len(sys.argv) > 4 else 1.0
    render(sys.argv[1], sys.argv[2], still, spd)
