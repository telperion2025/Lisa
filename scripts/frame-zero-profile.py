#!/usr/bin/env python3
"""frame-zero-profile.py - where the time goes from power-on to the boot
ROM's first full screen (roadmap step 428, "frame zero").

    scripts/frame-zero-profile.py [--model 2/5] [--steps 12000000] [--window 1000000]

Runs lisarun from power-on with no disk in windows of --window steps (a
fresh run to each window's end, --fixed-clock, so every run retraces the
same path) and prints, for each window: the host time it took, the
emulated time it covers, and the boot ROM loop the CPU spent most of
it in (the busiest PC of the window, with its line from
docs/research/rom-disasm). The last lines give the totals and the
speed against a real Lisa: the budget is that frame zero must come up
faster than on the real machine.
"""
import argparse
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, "build", "lisarun")
DISASM = os.path.join(ROOT, "docs", "research", "rom-disasm", "lisa2_boot_H_FE0000.asm")


def run(model, steps):
    """Runs lisarun twice for the same steps: once with the profile, which
    gives the busiest places, and once without, because the profile would
    spoil the time."""
    out = subprocess.run([LISARUN, "--model", model, "--disk", "", "--fixed-clock",
                          "--steps", str(steps), "--profile"],
                         capture_output=True, text=True).stdout + \
        subprocess.run([LISARUN, "--model", model, "--disk", "", "--fixed-clock",
                        "--steps", str(steps)], capture_output=True, text=True).stderr
    return out


def parse(out):
    """Takes the numbers out of what lisarun prints: how often each address
    ran, the milliseconds, the emulated seconds and the processor's cycles."""
    pcs, ms, emu, cyc = {}, None, None, None
    section = None
    for line in out.splitlines():
        # The list of addresses goes from its heading to the first line that
        # is not indented.
        if line.startswith("top PCs"):
            section = "pc"
            continue
        if line and not line.startswith("  "):
            section = None
        if section == "pc":
            pc, n = line.split()
            pcs[int(pc, 16)] = int(n)
        m = re.match(r"(\d+) steps in (\d+) ms", line)
        if m:
            ms = int(m.group(2))
        m = re.match(r"emulated time ([\d.]+) s .*?; (\d+) CPU cycles", line)
        if m:
            emu, cyc = float(m.group(1)), int(m.group(2))
    return pcs, ms, emu, cyc


def disasm_lines():
    """The ROM's disassembly, as a dictionary from the address to the
    instruction."""
    lines = {}
    if os.path.exists(DISASM):
        with open(DISASM) as f:
            for line in f:
                m = re.match(r"([0-9A-F]{6}): \S+\s+(.*)", line)
                if m:
                    lines[int(m.group(1), 16)] = m.group(2).strip()
    return lines


def main():
    """The command line, and one run for each window."""
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="2/5")
    ap.add_argument("--steps", type=int, default=12000000)
    ap.add_argument("--window", type=int, default=1000000)
    a = ap.parse_args()
    if not os.path.exists(LISARUN):
        sys.exit("build/lisarun is missing: run make")
    dis = disasm_lines()
    prev_pcs, prev_ms, prev_emu = {}, 0, 0.0
    print("frame zero on the %s: %d steps in windows of %d" % (a.model, a.steps, a.window))
    print("%10s %8s %9s  %s" % ("steps", "host ms", "emu s", "busiest loop"))
    ms = emu = cyc = 0
    # Each run starts at power-on, so that the difference between two runs is
    # the window between their ends.
    for end in range(a.window, a.steps + 1, a.window):
        pcs, ms, emu, cyc = parse(run(a.model, end))
        # the top-40 list of a longer run may drop a PC the shorter one had;
        # the busiest PC of the window is still the largest difference
        diff = {pc: n - prev_pcs.get(pc, 0) for pc, n in pcs.items()}
        top = max(diff, key=diff.get) if diff else None
        what = "%.6X %s" % (top, dis.get(top, "")) if top is not None else ""
        print("%10d %8d %9.2f  %s" % (end, ms - prev_ms, emu - prev_emu, what))
        prev_pcs, prev_ms, prev_emu = pcs, ms, emu
    print("total: %d ms on this host for %.2f s of Lisa time (%d CPU cycles): %.1fx a real Lisa"
          % (ms, emu, cyc, emu * 1000.0 / max(ms, 1)))


if __name__ == "__main__":
    main()
