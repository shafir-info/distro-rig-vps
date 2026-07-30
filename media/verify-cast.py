#!/usr/bin/env python3
"""Lint a recorded cast before it is rendered or published.

    python3 media/verify-cast.py media/demo.cast

Exits non-zero on any failure, so it can gate the render step.

SCOPE -- read this before trusting a PASS. This is a partial lint, not a proof that the demo is
correct. It checks rendered `exit N` lines, a fixed list of output markers, common home-directory
paths, and identifiers belonging to THE ACCOUNT RUNNING THE LINT. It therefore cannot:
  * notice a failure that is not rendered as an `exit N` line;
  * confirm beats it has not been told about;
  * identify the recorder when the recording was made by a different account (as the shipped
    nested recording was) -- it can only prove the LINTING account's identity is absent.
Reading the transcript with cast2text.py remains required.

Four checks, each covering a way a recording can be wrong while still looking correct:

  1. NO FAILED VERB. Any `exit N` envelope means a step did not do what its narration says.
     `exit null` counts: it is what an empty or unparseable envelope renders as.
  2. REQUIRED BEATS, IN OUTPUT ONLY. A beat must appear in command OUTPUT, not in the echoed
     command. Matching the whole transcript lets `systemctl is-active demo` satisfy a check
     for "active" while the command actually failed.
  3. NO RECORDER IDENTITY. A cast captures a real session, and the GIF renders it as pixels
     where no grep can reach. Rather than denylisting known-bad tokens -- a spelling variant
     defeats that -- this resolves the CURRENT user and their real group memberships and
     flags any that are not rig-relevant.
  4. CLEAN HEADER. asciinema stores the invocation verbatim, so an absolute path publishes
     the recorder's home directory.
"""
import getpass
import grp
import json
import os
import pathlib
import re
import sys

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")

# Groups the demo is *entitled* to show, because the boundary proof is about them.
RIG_GROUPS = {"drvpsctl", "drvpsvc"}

# Output (not command echo) that must be present for the demo to prove what it narrates.
# A leading "=" means the OUTPUT LINE must equal the rest exactly. Use it whenever a failure
# string contains the success string -- "inactive" contains "active", so a substring test would
# pass on a dead unit.
REQUIRED_BEATS = [
    "not in wheel", "not in sudo", "not in kvm", "not in libvirt",
    "not readable by this user",
    "=0",                                       # EXACT line: `id -u` in the guest
    "drvps-vm-",                                # create returned an id
    "Fedora Linux 44",
    "=active",                                  # EXACT line: "inactive" must not satisfy it
    "BLOCKED (deny-by-default)",
    "rpm database and package tooling deleted",
    "dnf: BROKEN",
    "systemctl: BROKEN",
    "marker: GONE",
    "dnf: back",
    "systemctl: back",
]


# Output that must NEVER appear: an inverted outcome. Required-beat checks alone cannot catch
# these -- a demo where the fence failed or the damage did not land would simply be missing a
# beat, which reads the same as a truncated run.
FORBIDDEN = [
    "HOST SUDO AVAILABLE",
    # NOTE: no marker for sudo's refusal text. `sudo -n true` proves only whether that exact
    # command succeeds non-interactively; its failure cannot distinguish "no sudo policy" from
    # password-gated or command-specific policy -- modern sudo hides membership on purpose. The
    # publication workflow establishes the absence of policy separately, as root, before recording.
    "REACHED THE INTERNET",
    "/dev/kvm IS readable",
    "IN wheel", "IN sudo", "IN kvm", "IN libvirt",
    "dnf works",            # printed only if the wreck step failed to break dnf
    "systemctl works",
]


def classify(path):
    """Split the replayed transcript into (command echoes, narration, real output)."""
    lines = [l for l in pathlib.Path(path).read_text(encoding="utf-8",
                                                     errors="replace").splitlines() if l.strip()]
    header = json.loads(lines[0])
    ver = header.get("version", 2)
    chunks = []
    for ln in lines[1:]:
        try:
            ev = json.loads(ln)
        except json.JSONDecodeError:
            continue
        if isinstance(ev, list) and len(ev) >= 3 and ev[1] == "o":
            chunks.append(ev[2])
    raw = "".join(chunks).replace("\r\n", "\n").replace("\r", "\n")
    # Classify on the RAW line, by the colour prefix record-demo.sh emits for each kind.
    # A leading-whitespace heuristic cannot work: real guest output is often indented
    # (`trust list` prints "    label: ..."), and would be misread as narration.
    C_CMD, C_NOTE, C_SAY = "\x1b[38;5;35m$", "\x1b[38;5;245m", "\x1b[1;38;5;39m=="
    cmds, notes, out = [], [], []
    for rawline in raw.split("\n"):
        plain = ANSI.sub("", rawline)
        if rawline.startswith(C_CMD):
            cmds.append(plain.lstrip("$ "))
        elif rawline.startswith(C_SAY) or rawline.startswith(C_NOTE):
            notes.append(plain.strip())
        elif plain.strip():
            out.append(plain)
    return header, cmds, notes, out, ANSI.sub("", raw)


def main(path):
    header, cmds, notes, out, text = classify(path)
    fail = []
    out_blob = "\n".join(out)

    # 1 -- a non-zero envelope means the rig refused or the verb died
    for line in out:
        if re.match(r"^\s*exit (?:[1-9]|null)", line):
            fail.append(f"FAILED VERB: {line[:90]}")

    # 2 -- beats must be proven by OUTPUT, never by the echoed command
    stripped = [l.strip() for l in out]
    for beat in REQUIRED_BEATS:
        if beat.startswith("="):
            want = beat[1:]
            if want in stripped:
                continue
            near = [l for l in stripped if want in l]
            hint = f" (saw {near[0]!r}, which is not an exact match)" if near else ""
            fail.append(f"MISSING BEAT: exact output line {want!r}{hint}")
            continue
        if beat in out_blob:
            continue
        where = " (appears only in the echoed command)" if beat in "\n".join(cmds) else ""
        fail.append(f"MISSING BEAT: {beat!r}{where}")

    # 2b -- an inverted outcome is worse than a missing one: it means the property failed
    for bad in FORBIDDEN:
        if bad in out_blob:
            fail.append(f"FORBIDDEN OUTPUT: {bad!r} -- the demonstrated property did not hold")

    # 3 -- the recorder's own identity must not be in the artifact
    user = getpass.getuser()
    if re.search(rf"\b{re.escape(user)}\b", text):
        fail.append(f"IDENTITY LEAK: the recording contains the current username {user!r}")
    try:
        mine = {grp.getgrgid(g).gr_name for g in os.getgroups()}
    except (KeyError, OSError):
        mine = set()
    for g in sorted(mine - RIG_GROUPS):
        if re.search(rf"\b{re.escape(g)}\b", text):
            fail.append(f"IDENTITY LEAK: non-rig group {g!r} of the recorder is visible on screen")
    for pat in (r"/home/[A-Za-z0-9._-]+", r"/root/"):
        for hit in set(re.findall(pat, text)):
            fail.append(f"PATH LEAK: {hit} appears in the recording")

    # 4 -- the header records the invocation verbatim
    cmd = header.get("command") or ""
    if cmd.startswith("/") or "/home/" in cmd:
        fail.append(f"HEADER LEAK: absolute invocation recorded: {cmd!r}")
    if user and user in cmd:
        fail.append(f"HEADER LEAK: username in the recorded invocation: {cmd!r}")

    n_events = len([l for l in pathlib.Path(path).read_text().splitlines() if l.strip()]) - 1
    print(f"{path}: {n_events} events · {len(cmds)} commands · {len(out)} output lines")
    if fail:
        print(f"\nFAIL — {len(fail)} problem(s):")
        for f in fail:
            print(f"  - {f}")
        return 1
    print("PASS — configured lint checks passed. Read the transcript before publishing.")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: verify-cast.py <file.cast>")
    sys.exit(main(sys.argv[1]))
