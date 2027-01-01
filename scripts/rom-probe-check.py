#!/usr/bin/env python3
"""Check the results of the entry-point probe (tests/rom-probe/probe.s, run
by scripts/rom-probe.sh) against docs/synthetic-roms-spec.md section 3.

  scripts/rom-probe-check.py RUN.txt PROBE.bin   (lisarun's output with --dump 1000:3200)

Each probe call starts with every register at a sentinel ($D0D0D0D0 for
D0 and so on) except its arguments. MUST lines are the calling convention
software depends on; NOTE lines report values the spec leaves free (error
codes nobody reads, the floppy routine after a hard-disk start-up).

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
from __future__ import annotations

import sys

REGS = [f"D{i}" for i in range(8)] + [f"A{i}" for i in range(8)]
SENT = {f"D{i}": int(f"D{i}" * 4, 16) for i in range(8)}
SENT.update({f"A{i}": int(f"A{i}" * 4, 16) for i in range(7)})
HDR, BUF = 0x3F00, 0x4000
SP_CALL = 0x7EFFC          # SP inside a probe subroutine
SP_LOOP = 0x7EFF4          # ... inside the checksum loop (8 bytes saved)


def block10() -> tuple[bytes, bytes]:
    """The header and data rom-probe.sh writes to block 10."""
    hdr = bytes((0x40 + i) & 0xFF for i in range(20))
    data = bytes((i * 7 + 3) & 0xFF for i in range(512))
    return hdr, data


def rol_sum(words: list) -> int:
    """The checksum that the ROM uses for blocks: add a word, then rotate
    left."""
    s = 0
    for w in words:
        s = (s + w) & 0xFFFF
        s = ((s << 1) | (s >> 15)) & 0xFFFF
    return s


# The words that the checksum is tried on.
PATS = [(0, 0, 0, 0), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 0, 1), (0x8000, 0, 0, 0),
        (0, 0x8000, 0, 0), (0x1234, 0x5678, 0x9ABC, 0xDEF0), (0xFFFF,) * 4]


def calls() -> list:
    """(name, kind, inputs, expected SP, extra) for each stored result."""
    # Reads of the hard disk: a block that is there and two that are not.
    hd = {"D2": 0x1200000, "D3": 0x5A5A000A, "D4": 3}
    out = []
    for blk, name, buf in ((10, "block 10", BUF), (9728, "block 9728 (past the end)", 0x6000),
                           (0xFFFFFF, "block $FFFFFF", 0x6000)):
        out.append((f"$90 {name}", "hd", dict(hd, D1=blk, A1=buf - 0x100, A2=buf),
                    SP_CALL, blk))
    # Reads of the floppy, all of which are expected to fail.
    fd = {"D2": 0x300000, "A1": 0x1FF00, "A2": 0x3000, "A0": 0xFCC001, "A3": 0xFCDD81}
    for d1, name in ((0x80000000, "drive $80 sector 0 track 0"), (0x80001E00, "sector 30"),
                     (0x8000005A, "track 90"), (0, "drive 0")):
        out.append((f"$94 {name}", "fd", dict(fd, D1=d1, D7=d1), SP_CALL, None))
    # The checksum, over words next to each other and over the parallel port's
    # layout, in which every second byte counts.
    for d1, how in ((0, "next to each other"), (1, "a byte apart")):
        for p in PATS:
            out.append(("$BC " + " ".join(f"{w:04X}" for w in p) + ", " + how, "ck",
                        {"D0": 0xD0D00003, "D1": d1, "A0": 0x2000}, SP_LOOP, list(p)))
    out.append(("$BC one word 1234, a byte apart", "ck",
                {"D0": 0xD0D00000, "D1": 1, "A0": 0x2000}, SP_CALL, [0x1234]))
    out.append(("$BC 1234 5678 a byte apart from odd $2001", "ck",
                {"D0": 1, "D1": 1, "A0": 0x2001}, SP_CALL, [0x1234, 0x5678]))
    _, data = block10()
    out.append(("$BC 256 words (block 10), D1 = $D1D10000", "ck",
                {"D0": 0xD000FF, "D1": 0xD1D10000, "A0": BUF}, SP_CALL,
                [int.from_bytes(data[i:i + 2], "big") for i in range(0, 512, 2)]))
    out.append(("$BC 128 words (block 10, a byte apart)", "ck",
                {"D0": 0xD0007F, "A0": BUF}, SP_CALL,
                [data[i] << 8 | data[i + 2] for i in range(0, 512, 4)]))
    # Printing a text, and the two entries that do nothing.
    out.append(('$88 "PROBE 1" row $12 col $16', "msg", {"D5": 0x12, "D6": 0x16}, SP_CALL,
                (b"PROBE 1", 0x12, 0x16)))
    out.append(('$88 "...." row $1A col $1D', "msg", {"D5": 0x1A, "D6": 0x1D}, SP_CALL,
                (b"....", 0x1A, 0x1D)))
    out.append(("$9C (no operation)", "nop", {}, SP_CALL, None))
    out.append(("$A0 (no operation)", "nop", {}, SP_CALL, None))
    return out


def read_dump(path: str) -> bytes:
    """The memory from the hexadecimal dump in lisarun's output."""
    mem = bytearray()
    for line in open(path):
        if len(line) > 8 and line[6] == ":" and line[:6].isalnum():
            mem += bytes(int(x, 16) for x in line[7:].split()[:16])
    return bytes(mem)


def check(mem: bytes, out=sys.stdout) -> bool:
    """Checks all results. Each has 68 bytes: 16 registers, the condition
    codes, and two bytes to fill up."""
    ok = True
    if mem[:4] == b"LOAD":
        print("MUST the boot block's reads of blocks 1-3 failed", file=out)
        return False
    end = mem.find(b"PROB")
    if end < 0:
        print("MUST the probe did not finish (no end mark from $1000)", file=out)
        return False
    cl = calls()
    if end != 68 * len(cl):
        print(f"MUST {end // 68} results, not {len(cl)}", file=out)
        return False
    # where the probe keeps its two strings (from the image: rom-probe.sh
    # passes the probe binary's path as a second argument)
    msg_start = MSGS
    # Put the registers beside what they were before the call.
    for i, (name, kind, inp, sp, extra) in enumerate(cl):
        r = mem[68 * i:68 * i + 68]
        v = {REGS[k]: int.from_bytes(r[4 * k:4 * k + 4], "big") for k in range(16)}
        carry = int.from_bytes(r[64:66], "big") & 1
        start = dict(SENT, **inp)
        changed = [k for k in REGS[:15] if v[k] != start[k]]
        lines = []

        def must(cond, what):
            """A line about something that has to be so."""
            nonlocal ok
            lines.append(("ok   " if cond else "MUST ") + what)
            ok = ok and cond

        def note(what):
            """A line of information."""
            lines.append("NOTE " + what)

        must(v["A7"] == sp, f"SP back to ${sp:05X} (${v['A7']:05X})")
        # Hard disk: only a good block has fixed results.
        if kind == "hd":
            if extra == 10:
                must(carry == 0 and v["D0"] == 0, f"carry clear, D0 = 0 (carry {carry}, D0 ${v['D0']:08X})")
                hdr, data = block10()
                must(mem[HDR - 0x1000:HDR - 0x1000 + 20] == hdr, "the 20-byte header at A1")
                must(mem[BUF - 0x1000:BUF - 0x1000 + 512] == data, "the 512 data bytes at A2")
                must(v["A0"] == 0xFCD901, f"A0 = $FCD901 (${v['A0']:08X})")
                must(set(changed) <= {"D0", "A0"},
                     "other registers unchanged" + (f" (changed: {', '.join(changed)})" if changed else ""))
            else:
                note(f"carry {carry}, D0 ${v['D0']:08X}, changed: {', '.join(changed) or 'none'}")
        # Floppy: nothing is required.
        elif kind == "fd":
            note(f"carry {carry}, D0 ${v['D0']:08X}, changed: {', '.join(changed) or 'none'}")
        # Checksum: the carry says whether the sum is not zero.
        elif kind == "ck":
            words = extra
            s = rol_sum(words)
            must(carry == (s != 0), f"carry {carry} (sum ${s:04X}: {'bad' if s else 'good'})")
            must(set(changed) <= {"D0", "D2", "D3", "A0"},
                 "D1, D4-D7, A1-A6 unchanged" + (f" (changed: {', '.join(changed)})" if changed else ""))
            if v["D3"] == s and v["D2"] == words[-1]:
                lines.append(f"ok   D3 = sum ${s:04X}, D2 = last word ${words[-1]:04X} (high words 0)")
            else:
                note(f"D3 ${v['D3']:08X}, D2 ${v['D2']:08X} (H: D3 the sum ${s:04X}, D2 the last word, high words 0)")
            step = 4 if start["D1"] & 0xFFFF else 2
            a0_end = inp["A0"] + step * len(words)
            if v["A0"] == a0_end and v["D0"] & 0xFFFF == 0xFFFF:
                lines.append("ok   A0 past the block, D0.w = $FFFF")
            else:
                note(f"A0 ${v['A0']:08X} (H: ${a0_end:08X}), D0 ${v['D0']:08X} (H: low word $FFFF)")
            hi = inp["D0"] >> 16
            if (v["D0"] >> 16) != hi:
                note(f"D0's high word ${v['D0'] >> 16:04X} (was ${hi:04X})")
        # Message: the pointer and the column have moved on.
        elif kind == "msg":
            text, row, col = extra
            must(v["A3"] - len(text) - 1 == msg_start[text],
                 f"A3 just past the zero (${v['A3']:08X})")
            must(v["D6"] == col + len(text), f"D6 = column + length = ${col + len(text):X} (${v['D6']:X})")
            if v["D5"] == row * 10:
                lines.append(f"ok   D5 = row x 10 = ${row * 10:X}")
            else:
                note(f"D5 ${v['D5']:08X} (H: row x 10 = ${row * 10:X})")
            must(set(changed) <= {"A3", "D5", "D6"},
                 "other registers unchanged" + (f" (changed: {', '.join(changed)})" if changed else ""))
        # No operation.
        elif kind == "nop":
            must(not changed,
                 "no register changed" + (f" (changed: {', '.join(changed)})" if changed else ""))
        print(name, file=out)
        for ln in lines:
            print("  " + ln, file=out)
    return ok


# The addresses of the two texts, which main finds out.
MSGS: dict = {}


def find_messages(probe_bin: str) -> None:
    """The run-time addresses of the probe's strings (loaded at $20000)."""
    b = open(probe_bin, "rb").read()
    for text in (b"PROBE 1", b"...."):
        MSGS[text] = 0x20000 + b.index(text + b"\0")


def main(argv: list) -> int:
    """The command line."""
    if len(argv) != 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    find_messages(argv[2])
    ok = check(read_dump(argv[1]))
    print("RESULT: " + ("pass" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
