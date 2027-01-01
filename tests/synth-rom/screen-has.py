#!/usr/bin/env python3
"""screen-has.py - does a lisarun screen (PBM) show these texts in the
replacement boot ROM's font? The font is read from the ROM image through
its map file; a text matches at any byte column and any line, as the ROM
draws it (8 dots a character, the leftmost in bit 7).

    python3 -I tests/synth-rom/screen-has.py SCREEN.pbm ROM.bin MAP.json TEXT...

Prints each text that is missing; exit 1 if any is.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import json
import sys


def read_pbm(path):
    """Reads a black and white picture and gives its rows as bytes."""
    d = open(path, "rb").read()
    parts, i = [], 0
    # The header has three words: the kind, the width and the height. Comments
    # may stand between them.
    while len(parts) < 3:
        while d[i:i + 1].isspace():
            i += 1
        if d[i:i + 1] == b"#":
            while d[i:i + 1] != b"\n":
                i += 1
            continue
        j = i
        while not d[j:j + 1].isspace():
            j += 1
        parts.append(d[i:j])
        i = j
    w, h = int(parts[1]), int(parts[2])
    i += 1                              # one space before the data
    rb = (w + 7) // 8                   # bytes in a row
    return [d[i + r * rb:i + (r + 1) * rb] for r in range(h)]


def main():
    """Looks for every text, and counts those that are missing."""
    pbm, rom, mapf, texts = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
    rows = read_pbm(pbm)
    img = open(rom, "rb").read()
    # The map file says where the ROM keeps its font: 8 bytes for each
    # character, beginning with the space.
    f = json.load(open(mapf))["font"]
    font = {chr(32 + c): img[f["offset"] + 8 * c:f["offset"] + 8 * c + 8] for c in range(f["count"])}
    missing = 0
    for t in texts:
        # The eight rows of dots that the text would make.
        glyph_rows = [bytes(font.get(ch, font["?"])[r] for ch in t) for r in range(8)]
        found = False
        # Search every line for the first row, and compare the other seven
        # below it.
        for y in range(len(rows) - 8):
            k = rows[y].find(glyph_rows[0])
            while k >= 0 and not found:
                if all(rows[y + r][k:k + len(t)] == glyph_rows[r] for r in range(8)):
                    found = True
                k = rows[y].find(glyph_rows[0], k + 1)
            if found:
                break
        if not found:
            print(f"missing: {t!r}")
            missing += 1
    sys.exit(1 if missing else 0)


if __name__ == "__main__":
    main()
