#!/usr/bin/env python3
"""pbm-to-png.py - turn lisarun --screen captures (binary PBM, P4) into PNG.

    scripts/pbm-to-png.py FILE.pbm [FILE.pbm ...]

Writes FILE.png beside each. Uses only the standard library. A 720x364
Lisa screen is written 720x546 (each line 1.5 times, as the window shows
it: the Lisa's dots are taller than wide); any other size (the Mac XL
Screen Kit's 608x431, square dots) as it is.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import struct
import sys
import zlib


def read_pbm(path):
    data = open(path, "rb").read()
    fields, pos = [], 0
    while len(fields) < 3:
        while data[pos:pos + 1].isspace():
            pos += 1
        if data[pos:pos + 1] == b"#":
            pos = data.index(b"\n", pos)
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
    stride = (w + 7) // 8
    rows = [data[pos + y * stride: pos + (y + 1) * stride] for y in range(h)]
    return w, h, rows


def write_png(path, w, rows):
    # 1-bit greyscale: PBM has 1 = black, PNG 0 = black.
    raw = b"".join(b"\x00" + bytes(b ^ 0xFF for b in r) for r in rows)

    def chunk(kind, body):
        c = struct.pack(">I", len(body)) + kind + body
        return c + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, len(rows), 1, 0, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    open(path, "wb").write(png)


def main():
    for path in sys.argv[1:]:
        w, h, rows = read_pbm(path)
        if (w, h) == (720, 364):
            rows = [rows[y * 2 // 3] for y in range(546)]
        out = path[:-4] + ".png" if path.endswith(".pbm") else path + ".png"
        write_png(out, w, rows)


if __name__ == "__main__":
    main()
