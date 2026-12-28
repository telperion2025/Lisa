#!/usr/bin/env python3
"""profile-logical-to-raw.py - convert a ProFile image in Lisa OS logical
block order to lisarun raw format.

    scripts/profile-logical-to-raw.py IN.image OUT.raw
"""
# Convert a ProFile image kept in the OS's logical block order (532-byte
# blocks: the spare-table block first, then each block as 512 data bytes
# followed by its 20-byte tag, as in the bitsavers Office System 1.0
# images) to lisarun's raw format: the blocks in the order the drive is
# asked for them (the OS asks for block L as L with its low 4 bits remapped
# by the 9:1 table, OS/source-LDPROF.TEXT intertabl), each 20-byte tag
# then 512 data bytes.
import sys
src, dst = sys.argv[1], sys.argv[2]
d = open(src, 'rb').read()
inter = [0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11]
# The other direction: which logical block is at a place of the drive.
inv = [inter.index(i) for i in range(16)]
out = bytearray()
# The 9728 blocks of a 5 MB ProFile. Block 0 of the file is the spare table
# and is left out.
for p in range(9728):
    l = (p & ~15) | inv[p & 15]
    b = d[532 * (l + 1): 532 * (l + 2)]
    if len(b) < 532: b = b + bytes(532 - len(b))
    out += b[512:532] + b[:512]
open(dst, 'wb').write(out)
