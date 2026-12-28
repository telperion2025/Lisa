#!/usr/bin/env python3
"""screen-text.py - read the text on a Lisa console screen saved by lisarun.

    scripts/screen-text.py SCREEN.pbm            print the screen's text
    scripts/screen-text.py --learn FONT SCREEN.pbm TEXT.txt ...
                                                 add glyphs to FONT
    scripts/screen-text.py --xenix SCREEN.pbm    read a Xenix console screen
    scripts/screen-text.py --carthage SCREEN.pbm read a Carthage console screen

--xenix (before the other arguments) reads Xenix 3.0's console: the
same 8 x 10 pixel cells, but the first line's cells start at y = 18, and
the glyphs are its own (scripts/xenix-font.txt).

--carthage reads Carthage's console (carthage/sys/cons.pas): 8 x 9
pixel cells from the top left corner, the glyphs those of
pascal/src/font8x8.inc with a blank ninth row, in either video (the
cursor and reverse video are inverted cells). It works on the Lisa's
720 x 364 screen and the Macintosh XL's 608 x 431.

The Workshop console draws a fixed 8 x 10 pixel cell grid: column c
covers x = 8c .. 8c+7, text line k has its capitals' tops at y = 40 + 10k
(lisarun's 720 x 364 screen). Each cell's 80 pixels are looked up in a
glyph table (scripts/workshop-font.txt, one "hex char" per line) learnt
from screens whose text was typed in by hand. A cell that is not in the
table reads as '?', a blank cell as ' '.

Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
"""
import os
import sys

CELL_W, CELL_H, TOP = 8, 10, 38         # of the Workshop's console
FONT = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                    "workshop-font.txt")


def read_pbm(path):
    """Reads a binary black and white picture. Returns the width, the height,
    the bits, and the bytes in a row."""
    data = open(path, "rb").read()
    fields, pos = [], 0
    # The three fields of the header, with comments skipped.
    while len(fields) < 3:
        while data[pos:pos + 1].isspace():
            pos += 1
        if data[pos:pos + 1] == b"#":
            pos = data.index(b"\n", pos) + 1
            continue
        end = pos
        while not data[end:end + 1].isspace():
            end += 1
        fields.append(data[pos:end])
        pos = end
    if fields[0] != b"P4":
        raise SystemExit("%s: not a binary PBM" % path)
    w, h = int(fields[1]), int(fields[2])
    pos += 1
    bpr = (w + 7) // 8
    return w, h, data[pos:pos + bpr * h], bpr


def cells(path):
    """Yield one list of cell keys (hex strings) per text line."""
    w, h, bits, bpr = read_pbm(path)
    for top in range(TOP, h - CELL_H + 1, CELL_H):
        line = []
        for c in range(w // CELL_W):
            key = bytes(bits[(top + r) * bpr + c] for r in range(CELL_H))
            line.append(key.hex())
        yield line


def load_font(path=None):
    """Reads a glyph table: from the 20 hexadecimal digits of a cell to its
    character."""
    path = FONT if path is None else path
    font = {}
    if os.path.exists(path):
        # the learned fonts are UTF-8; xenix-font.txt is Latin-1, as
        # make-iwfont.py writes it for imagewriter-to-png.py
        raw = open(path, "rb").read()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            text = raw.decode("latin-1")
        for row in text.split("\n"):
            row = row.rstrip("\n")
            if row:
                font[row[:20]] = row[21:]
    return font


def text(path, font=None):
    """The lines of text on a screen, without spaces and empty lines at the
    end."""
    font = load_font() if font is None else font
    blank = "00" * CELL_H
    lines = []
    for line in cells(path):
        lines.append("".join(" " if k == blank else font.get(k, "?")
                             for k in line).rstrip())
    while lines and not lines[-1]:
        lines.pop()
    return lines


def learn(font_path, pairs):
    """Adds the glyphs of screens whose text is known. A glyph that already
    means another character is an error."""
    font = load_font(font_path)
    for pbm, txt in pairs:
        want = open(txt, encoding="utf-8").read().split("\n")
        for k, line in enumerate(cells(pbm)):
            ref = want[k] if k < len(want) else ""
            for c, key in enumerate(line):
                ch = ref[c] if c < len(ref) else " "
                if ch == " " or ch == "\x00":
                    continue
                old = font.get(key)
                if old is not None and old != ch:
                    raise SystemExit("%s line %d col %d: %r already %r"
                                     % (pbm, k, c, ch, old))
                font[key] = ch
    with open(font_path, "w", encoding="utf-8") as f:
        for key, ch in sorted(font.items(), key=lambda kv: (kv[1], kv[0])):
            f.write("%s %s\n" % (key, ch))
    return len(font)


def carthage_font():
    """The console's glyphs, keyed as cells() keys them."""
    inc = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                       "..", "pascal", "src", "font8x8.inc")
    font = {}
    code = 32
    for row in open(inc, encoding="utf-8"):
        row = row.strip()
        if not row.startswith("($"):
            continue
        vals = [int(v.strip(" $"), 16)
                for v in row[1:row.index(")")].split(",")]
        # bit 0 is the leftmost dot in the font, bit 7 in a PBM byte
        rows = [int("{:08b}".format(v)[::-1], 2) for v in vals] + [0]
        if code != 32:
            font[bytes(rows).hex()] = chr(code)
            font[bytes(r ^ 0xFF for r in rows).hex()] = chr(code)
        code += 1
    font["ff" * 9] = " "
    return font


# The command line. The other consoles only change where the lines begin, how
# high they are, and which font is used.
if __name__ == "__main__":
    args = sys.argv[1:]
    if args and args[0] == "--carthage":
        args = args[1:]
        TOP, CELL_H = 0, 9
        for p in args:
            print("\n".join(text(p, carthage_font())))
        sys.exit(0)
    if args and args[0] == "--xenix":
        args = args[1:]
        TOP = 18
        FONT = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "xenix-font.txt")
    if args and args[0] == "--learn":
        n = learn(args[1], list(zip(args[2::2], args[3::2])))
        print("%d glyphs" % n)
    else:
        for p in args:
            print("\n".join(text(p)))
