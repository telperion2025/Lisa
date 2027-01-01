#!/usr/bin/env python3
"""imagewriter-to-png.py - draw what an ImageWriter would print from the
bytes the Lisa sent it (lisarun --printer FILE), one PNG per page.

    scripts/imagewriter-to-png.py PRINTER_FILE [OUT_PREFIX]

Pages are written as OUT_PREFIX-1.png, -2.png, ... (default: the printer
file's name without its extension). Needs only the Python standard library.

The Lisa Office System's "Imagewriter / || DMP" driver prints everything
as dot graphics, so only the codes it uses are drawn (from the ImageWriter
II reference manual): ESC G nnnn and ESC S nnnn (nnnn graphics bytes),
ESC g nnn (nnn x 8 bytes), ESC V nnnn b (byte b, nnnn times), ESC F nnnn
(head to dot nnnn), ESC T nn (line feed of nn/144 inch), ESC f / ESC r
(feed forwards / backwards), the pitch codes ESC n N E e q Q p P (72, 80,
96, 107, 120, 136, 144 and 160 dots an inch), ESC L nnn (left margin),
ESC R nnn c (character c, nnn times), ESC c (reset: pitch, line feed,
margin and direction back to their power-on settings), LF, CR and FF. A graphics byte is one column of eight dots, the low bit
at the top, the dots 1/72 inch apart. A printable character (32-126, as
Xenix's lpr sends) is drawn from scripts/xenix-font.txt, ten rows 1/72
inch apart in a cell eight dots wide at the pitch set, or 96 dots an inch
(12 characters an inch) before any pitch code [TBD: the factory setting].
The page is 8 x 11 inches at 160 x 144 dots an inch.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os
import struct
import sys
import zlib

PITCH = {b'n': 72, b'N': 80, b'E': 96, b'e': 107, b'q': 120, b'Q': 136,
         b'p': 144, b'P': 160}
W, H = 8 * 160, 11 * 144          # 1/160 inch across, 1/144 inch down


def write_png(path, rows):
    """rows: list of bytearrays of 0/1, W wide. 1 = ink."""
    raw = bytearray()
    for r in rows:
        raw.append(0)
        packed = bytearray((W + 7) // 8)
        for x, v in enumerate(r):
            if not v:
                packed[x >> 3] |= 0x80 >> (x & 7)   # 1-bit grey: 1 = white
        raw += packed

    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, len(rows), 1, 0, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(raw), 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(png)


def load_font():
    font = {}
    here = os.path.dirname(os.path.abspath(__file__))
    for line in open(os.path.join(here, 'xenix-font.txt'), encoding='latin-1'):
        line = line.rstrip('\n')
        if len(line) == 22 and ord(line[21]) not in font:
            font[ord(line[21])] = bytes.fromhex(line[:20])
    return font


CODES = b'#@[\\]`{|}~'


def load_national():
    """The national character sets, from pascal/src/iwfont.inc (made by
    scripts/make-iwfont.py): {country: {code: Latin-1 letter}}."""
    here = os.path.dirname(os.path.abspath(__file__))
    inc = open(os.path.join(here, '..', 'pascal', 'src', 'iwfont.inc'), encoding='latin-1').read()
    body = inc.split('IwNational: array[0..7, 0..9] of Byte = (', 1)[1].split(');', 1)[0]
    sets = {}
    for country, line in enumerate(l for l in body.splitlines() if '$' in l):
        vals = [int(v.strip().lstrip('($').rstrip(')'), 16) for v in line.strip().rstrip(',').split(',')]
        sets[country] = dict(zip(CODES, vals))
    return sets


def render(data):
    font = load_font()
    national = load_national()
    sw1 = 0          # option switch 1: bits 0-2 the national character set
    pitch_set = False
    pages, page = [], [bytearray(W) for _ in range(H)]
    x = 0.0          # head position, 1/160 inch
    y = 0            # paper position, 1/144 inch
    lf = 24          # line feed, 1/144 inch
    dpi = 160        # graphics dots an inch across
    margin = 0.0
    forward = True
    inked = False

    def column(b):
        nonlocal x, inked
        px = int(x)
        if 0 <= px < W:
            for bit in range(8):
                if b & (1 << bit):
                    for dy in (0, 1):
                        yy = y + bit * 2 + dy
                        if 0 <= yy < H:
                            page[yy][px] = 1
                            inked = True
            # A dot is wider than one column at the higher pitches.
            for fill in range(1, int(160 / dpi + 0.999)):
                if px + fill < W:
                    for bit in range(8):
                        if b & (1 << bit):
                            for dy in (0, 1):
                                if 0 <= y + bit * 2 + dy < H:
                                    page[y + bit * 2 + dy][px + fill] = 1
        x += 160 / dpi

    def character(c):
        nonlocal x, inked
        c = national[sw1 & 7].get(c, c)
        cdpi = dpi if pitch_set else 96
        wide = int(160 / cdpi + 0.999)
        rows = font.get(c, bytes(10))
        for row in range(10):
            for col in range(8):
                if rows[row] & (0x80 >> col):
                    px = int(x + col * 160 / cdpi)
                    for fill in range(wide):
                        for dy in (0, 1):
                            yy = y + row * 2 + dy
                            if 0 <= px + fill < W and 0 <= yy < H:
                                page[yy][px + fill] = 1
                                inked = True
        x += 8 * 160 / cdpi

    def num(i, n):
        # The counts are digits, with spaces around them: anything else is
        # no count. A sign used to step the parser back (ESC G-010 looped
        # for ever), and int() took control codes such as 1C-1F for spaces.
        s = data[i:i + n].strip(b' ')
        return int(s) if s and all(48 <= c <= 57 for c in s) else 0

    def new_page():
        nonlocal page, y, inked
        if inked:
            pages.append(page)
        page, y, inked = [bytearray(W) for _ in range(H)], 0, False

    i = 0
    while i < len(data):
        c = data[i]
        if c == 27 and i + 1 < len(data):
            k = data[i + 1:i + 2]
            i += 2
            if k in (b'G', b'S'):
                n = num(i, 4); i += 4
                for b in data[i:i + n]:
                    column(b)
                i += n
            elif k == b'g':
                n = num(i, 3) * 8; i += 3
                for b in data[i:i + n]:
                    column(b)
                i += n
            elif k == b'V':
                n = num(i, 4); b = data[i + 4] if i + 4 < len(data) else 0; i += 5
                for _ in range(n):
                    column(b)
            elif k == b'F':
                x = margin + num(i, 4) * 160 / dpi; i += 4
            elif k == b'T':
                lf = num(i, 2); i += 2
            elif k == b'L':
                margin = num(i, 3) * 160 / dpi; i += 3
            elif k == b'R':                             # ESC R nnn c: c, nnn times
                n = num(i, 3)
                b = data[i + 3] if i + 3 < len(data) else 0
                i += 4
                if 32 <= b <= 126:
                    for _ in range(n):
                        character(b)
            elif k == b'c':                             # reset: the power-on settings
                dpi, pitch_set, lf, sw1 = 160, False, 24, 0
                margin, x, forward = 0.0, 0.0, True
            elif k == b'D':                             # option switches on
                if i < len(data):
                    sw1 |= data[i]
                i += 2
            elif k == b'Z':                             # option switches off
                if i < len(data):
                    sw1 &= ~data[i]
                i += 2
            elif k == b'f':
                forward = True
            elif k == b'r':
                forward = False
            elif k in PITCH:
                dpi = PITCH[k]
                pitch_set = True
            # Others (< > direction, " Y o and so on) draw nothing.
            continue
        if c == 10:
            y += lf if forward else -lf
            if y >= H:
                new_page()
        elif c == 13:
            x = margin
        elif c == 12:
            new_page()
        elif 32 <= c <= 126:
            character(c)
        i += 1
    new_page()
    return pages


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    src = sys.argv[1]
    prefix = sys.argv[2] if len(sys.argv) > 2 else os.path.splitext(src)[0]
    pages = render(open(src, 'rb').read())
    for n, p in enumerate(pages, 1):
        write_png('%s-%d.png' % (prefix, n), p)
        print('%s-%d.png' % (prefix, n))
    if not pages:
        print('nothing printed')


if __name__ == '__main__':
    main()
