#!/usr/bin/env python3
"""Compare a boot ROM's hand-off snapshot with a golden one (test S2 of
docs/synthetic-roms.md section 8.2; the fields are those of
docs/synthetic-roms-spec.md sections 6 and 7).

  scripts/rom-compare.py GOLDEN.snap NEW.snap

A snapshot is what lisarun --rom-trace FILE writes to FILE.snapN at the
first instruction at $20000 (tests/rom-golden/ holds ROM H's and 3A's).

MUST lines are the interface: the hand-off registers, the low-memory fields
software reads, the exception vectors and the screen. A MUST failure makes
the exit status 1. NOTE lines report the rest (the ROM's own variables, the
MMU, the floppy controller's shared RAM): they may differ on purpose.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
from __future__ import annotations

import sys

REG_NAMES = [f"D{i}" for i in range(8)] + [f"A{i}" for i in range(8)]

# low-memory fields that must match the golden snapshot (spec section 6)
LOW_FIELDS = [
    (0x110, 4, "prom_screen"),
    (0x1B3, 1, "prom_bootdev"),
    (0x212, 6, "log_volume..vol_starts (write 0)"),
    (0x294, 4, "prom_memsize"),
    (0x2A4, 4, "prom_byte0"),
    (0x2A8, 4, "prom_realsize"),
    (0x2AF, 1, "system type"),
]
# the ROM's own variables and areas T6 showed are free: reported only
FREE = [(0x180, 0x300), (0x1B2, 0x1B3), (0x1FC, 0x204), (0x2B0, 0x2B6),
        (0x480, 0x484), (0x4AE, 0x4B0)]


def parse(path: str) -> dict:
    """Reads a snapshot into a dictionary. The first word of a line says what
    it holds."""
    snap = {"mem": bytearray(0x800), "seg": {}, "fdc": bytearray(256)}
    for line in open(path):
        f = line.split()
        if not f:
            continue
        if f[0] == "lisarun":
            snap["cmd"] = line.strip()
        elif f[0] == "step":
            snap["step"] = int(f[1])
        elif f[0] == "regs":
            vals = [int(x, 16) for x in f[1:17]]
            snap["regs"] = dict(zip(REG_NAMES, vals))
            snap["sr"] = int(f[17], 16)
            snap["usp"] = int(f[19], 16)
            snap["ssp"] = int(f[21], 16)
        elif f[0] == "mmu-context":
            snap["context"] = int(f[1])
            snap["setup"] = int(f[3])
        elif f[0] == "video-latch":
            snap["latch"] = int(f[1], 16)
        elif f[0] == "mem":
            a = int(f[1], 16)
            snap["mem"][a:a + 16] = bytes(int(x, 16) for x in f[2:18])
        elif f[0] == "seg":
            snap["seg"][(int(f[1]), int(f[2]))] = (f[4], f[6])
        elif f[0] == "fdc":
            a = int(f[1].rstrip(":"), 16)
            snap["fdc"][a:a + 32] = bytes(int(x, 16) for x in f[2:34])
    return snap


def long_at(mem: bytes, a: int) -> int:
    """A long from memory, high byte first."""
    return int.from_bytes(mem[a:a + 4], "big")


def compare(g: dict, n: dict, out=sys.stdout) -> bool:
    """Compares the snapshot n with the golden one g. True when all the MUST
    lines hold."""
    ok = True

    def must(cond: bool, what: str) -> None:
        """Prints the result of a condition that has to be met."""
        nonlocal ok
        print(("ok   " if cond else "MUST ") + what, file=out)
        ok = ok and cond

    # The registers. A start from an expansion card gives other ones than a
    # start from a disk.
    gr, nr = g["regs"], n["regs"]
    card = gr["D0"] == 0 and gr["D1"] == 0xE002
    names = ["D0", "D1", "A1"] if card else ["D0", "A1", "A2"]
    for r in names:
        must(gr[r] == nr[r], f"{r} = ${nr[r]:08X} (golden ${gr[r]:08X})")
    if card:
        # the card call is between the boot ROM and the card's own code,
        # both ours on the replacement (spec section 8): its stack is free
        print(("ok   " if g["ssp"] == n["ssp"] else "NOTE ") +
              f"SSP = ${n['ssp']:08X} (golden ${g['ssp']:08X}; free for the card call)", file=out)
    else:
        must(g["ssp"] == n["ssp"], f"SSP = ${n['ssp']:08X} (golden ${g['ssp']:08X})")
    must(g["sr"] == n["sr"], f"SR = ${n['sr']:04X} (golden ${g['sr']:04X})")

    # The fields of low memory that programs use.
    gm, nm = g["mem"], n["mem"]
    for a, ln, name in LOW_FIELDS:
        must(gm[a:a + ln] == nm[a:a + ln],
             f"${a:03X} {name} = {nm[a:a + ln].hex()} (golden {gm[a:a + ln].hex()})")

    bad = [v for v in range(2, 64) if not 0xFE0000 <= long_at(nm, v * 4) <= 0xFFFFFF]
    must(not bad, "vectors 2-63 point into the ROM" +
         (f" (not: {', '.join(str(v) for v in bad)})" if bad else ""))

    # The screen has to be where the video latch says.
    screen = long_at(nm, 0x110)
    base = long_at(nm, 0x2A4)       # $110 is logical; logical 0 is the first RAM byte
    must(n.get("latch", -1) * 0x8000 == screen + base,
         f"video latch ${n.get('latch', 0):02X} shows the screen at $110 "
         f"(${screen:06X}, physical ${screen + base:06X})")
    must(n.get("context") == 0 and n.get("setup") == 0,
         f"MMU context {n.get('context')} setup {n.get('setup')} (golden 0, 0)")

    # $100-$17F: $FF except $110-$113, as the OS copies the block
    block = [a for a in range(0x100, 0x180)
             if not 0x110 <= a < 0x114 and nm[a] != gm[a]]
    print(("ok   " if not block else "NOTE ") +
          f"$100-$17F as seen ({len(block)} bytes differ)", file=out)

    # From here on only information.
    diff = [a for a in range(0x800) if gm[a] != nm[a]
            and not any(s <= a < e for s, e in FREE)
            and not any(fa <= a < fa + fl for fa, fl, _ in LOW_FIELDS)
            and not 0x100 <= a < 0x180]
    print(f"NOTE {len(diff)} other low-memory bytes differ" +
          (": " + " ".join(f"${a:03X}" for a in diff[:24]) + (" ..." if len(diff) > 24 else "")
           if diff else ""), file=out)
    segs = [k for k in g["seg"] if g["seg"][k] != n["seg"].get(k)]
    ctx0 = [k for k in segs if k[0] == 0]
    print(f"NOTE {len(segs)} segment registers differ ({len(ctx0)} in context 0)", file=out)
    fd = [a for a in range(256) if g["fdc"][a] != n["fdc"][a]
          and a != 0x28 and not 0xC0 <= a < 0x100]
    print(f"NOTE {len(fd)} bytes of the floppy controller's shared RAM differ" +
          (": " + " ".join(f"${a:02X}" for a in fd[:16]) if fd else ""), file=out)
    print(f"NOTE hand-off at step {n.get('step')} (golden {g.get('step')})", file=out)
    return ok


def main(argv: list) -> int:
    """The command line."""
    if len(argv) != 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    ok = compare(parse(argv[1]), parse(argv[2]))
    print("RESULT: " + ("pass" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
