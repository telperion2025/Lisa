#!/usr/bin/env python3
"""gen-font.py - the replacement boot ROM's font (font.s) from the public
domain font8x8 in pascal/src/font8x8.inc (characters 32-126), each row
turned round so the leftmost dot is the most significant bit, as on the
Lisa's screen.

    python3 -I roms/synth/gen-font.py pascal/src/font8x8.inc OUT.s

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import re
import sys

# Every glyph is eight hex bytes in brackets.
src, out = sys.argv[1], sys.argv[2]
rows = re.findall(r"\(\s*((?:\$[0-9A-Fa-f]{2}\s*,\s*){7}\$[0-9A-Fa-f]{2})\s*\)", open(src).read())
assert len(rows) == 95, len(rows)
with open(out, "w") as f:
    f.write("| font.s - made by gen-font.py from font8x8 (public domain): characters\n"
            "| 32-126, 8 bytes each, the leftmost dot in bit 7.\n"
            "        .section .rodata\n        .globl  font\n"
            "font:\n")
    for i, r in enumerate(rows):
        # Pascal's $xx to a number, then its bits the other way round.
        bs = [int(x.strip()[1:], 16) for x in r.split(",")]
        bs = [int(f"{b:08b}"[::-1], 2) for b in bs]
        f.write("        .byte   " + ",".join(f"0x{b:02X}" for b in bs) + f"   | {chr(32 + i)!r}\n")
