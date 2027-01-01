#!/usr/bin/env python3
"""mkdisks.py - test disks for the replacement boot ROM's checks: a Sony
floppy (DC42) and a ProFile image whose block 0 is BOOT (a boot block,
id $AAAA in its tag) and block 1 the words 0..255; with --no-boot, block
0's id is 0, so the ROM must pass the disk over.

    python3 -I tests/synth-rom/mkdisks.py BOOT.bin OUTDIR

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os
import struct
import sys


def dc42(name, data, tags, encoding, fmt):
    """Makes a DiskCopy 4.2 image out of the sectors and their tags."""
    def ck(b):
        """The checksum of that format: add each word, and turn the sum right
        by one bit."""
        s = 0
        for i in range(0, len(b), 2):
            s = (s + (b[i] << 8 | b[i + 1])) & 0xFFFFFFFF
            s = ((s >> 1) | (s << 31)) & 0xFFFFFFFF
        return s
    # The header has 84 bytes: name, sizes, checksums, kind of disk, and the
    # number $0100 at the end.
    h = bytearray(84)
    h[0] = len(name)                    # the length, then the name
    h[1:1 + len(name)] = name.encode()
    # The checksum of the tags leaves out the first sector's.
    struct.pack_into(">IIII", h, 64, len(data), len(tags), ck(data), ck(tags[12:]))
    h[80], h[81] = encoding, fmt
    h[82], h[83] = 1, 0
    return bytes(h) + bytes(data) + bytes(tags)


def main():
    """Writes both disks twice: one that can start, and one that must be
    passed over."""
    boot = open(sys.argv[1], "rb").read()
    out = sys.argv[2]
    os.makedirs(out, exist_ok=True)
    # Block 1 holds the words 0 to 255, which bootcheck.s compares.
    pattern = b"".join(struct.pack(">H", i) for i in range(256))
    for label, bid in (("", 0xAAAA), ("-noboot", 0)):
        # Sony 400K: 800 blocks, 12-byte tags
        data = bytearray(800 * 512)
        tags = bytearray(800 * 12)
        data[0:len(boot)] = boot
        # The file number at offset 4 of the tag. $AAAA marks a boot block.
        struct.pack_into(">H", tags, 4, bid)
        data[512:1024] = pattern
        open(os.path.join(out, f"sony{label}.dc42"), "wb").write(
            dc42("synth-rom test", data, tags, 1, 0x22))
        # ProFile: 9728 blocks of 20 + 512 bytes
        hd = bytearray(532 * 9728)
        # On the ProFile the 20 tag bytes come before the data.
        struct.pack_into(">H", hd, 4, bid)
        hd[20:20 + len(boot)] = boot
        hd[532 + 20:532 + 532] = pattern
        open(os.path.join(out, f"profile{label}.img"), "wb").write(hd)


if __name__ == "__main__":
    main()
