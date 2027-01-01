#!/usr/bin/env python3
"""finish.py - make the replacement boot ROM's 16 KB image from the
linked binary: pad it, put the version word at $3FFC and the word at $3FFE
that makes the ROM's checksum come out at 0 (each word added, the sum
rotated left one bit, as $FE00BC and lisarun check it), split it into the
hi (even bytes) and lo (odd bytes) chips lisarun loads, and write the map
file scripts/rom-similarity.py reads.

    python3 -I roms/synth/finish.py BIN NM VERSION OUTDIR PREFIX

BIN is `objcopy -O binary` of the link, NM `nm` of it (for the font's and
the interface's addresses), VERSION the version word (0x0280 or 0x0380),
PREFIX synth_boot or synth_xl_boot.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import json
import os
import sys

SIZE = 0x4000
BASE = 0xFE0000


def rom_sum(img):
    """The ROM's checksum: add each word, rotate the sum left one bit."""
    s = 0
    for i in range(0, len(img), 2):
        s = (s + (img[i] << 8 | img[i + 1])) & 0xFFFF
        s = ((s << 1) | (s >> 15)) & 0xFFFF
    return s


def main():
    """Read the linked binary, complete it and write the images and the
    map."""
    binp, nmp, version, outdir, prefix = sys.argv[1:6]
    version = int(version, 0)
    code = open(binp, "rb").read()
    if len(code) > SIZE - 4:
        sys.exit(f"finish.py: the ROM is {len(code)} bytes; at most {SIZE - 4} fit")
    # nm's lines are ADDRESS TYPE NAME.
    syms = {}
    for line in open(nmp):
        parts = line.split()
        if len(parts) == 3:
            syms[parts[2]] = int(parts[0], 16)
    # Unused bytes are $FF, as in an erased EPROM.
    img = bytearray(code) + bytes([0xFF]) * (SIZE - len(code))
    img[0x3FFC] = version >> 8
    img[0x3FFD] = version & 0xFF
    img[0x3FFE] = img[0x3FFF] = 0
    s = rom_sum(img[:0x3FFE])
    # the last word w must give rol(s + w) = 0, so s + w = 0
    w = (-s) & 0xFFFF
    img[0x3FFE] = w >> 8
    img[0x3FFF] = w & 0xFF
    assert rom_sum(img) == 0
    os.makedirs(outdir, exist_ok=True)
    # The whole image, then the even and the odd bytes for the two chips.
    open(os.path.join(outdir, prefix + ".bin"), "wb").write(img)
    open(os.path.join(outdir, prefix + "_hi.bin"), "wb").write(img[0::2])
    open(os.path.join(outdir, prefix + "_lo.bin"), "wb").write(img[1::2])
    jt_end = syms["jumptab_end"] - BASE
    # Which bytes any Lisa ROM must have in common; the similarity check
    # leaves those out.
    cmap = {
        "exceptions": [
            [0, jt_end, "the reset and exception vectors and the jump table (spec section 4)"],
            [0x3FFC, 0x4000, "the version word and the checksum word"],
        ],
        "font": {"offset": syms["font"] - BASE, "height": 8, "count": 95,
                 "chars": "".join(chr(c) for c in range(32, 127))},
        "size": len(code),
    }
    with open(os.path.join(outdir, prefix + ".map.json"), "w") as f:
        json.dump(cmap, f, indent=1)
    print(f"{prefix}: {len(code)} of {SIZE} bytes used, version ${version:04X}, checksum word ${w:04X}")


if __name__ == "__main__":
    main()
