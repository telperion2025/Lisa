#!/usr/bin/env python3
"""hd-image.py - convert a hard disk image between lisarun's raw form and
DC42, the form LisaEm keeps its ProFile and Widget images in (step 587).

    scripts/hd-image.py to-dc42 RAW.img OUT.dc42 [NAME]
    scripts/hd-image.py to-raw IN.dc42 OUT.img
    scripts/hd-image.py info FILE

Raw: the blocks as the drive sends them, 532 bytes each, 20 header (tag)
bytes then 512 data bytes, block 0 first (5 MB ProFile 9728 blocks, 10 MB
Widget 19456). DC42: an 84-byte header, the 512-byte data of every block,
then the 20-byte tags of every block, block B at sector deinterleave5(B),
as LisaEm's src/storage/profile.c files it. lisarun reads either (lisarun
--hd FILE) and writes a DC42 image back as DC42; this is for moving images
by hand. The same layout as pascal/src/profile.pas.
"""
import struct
import sys

# the sizes in bytes; a raw block is a tag and its data
HDR, TAG, DATA, BLOCK = 84, 20, 512, 532
# The drive does not store neighbouring blocks next to each other. For each of
# 32 blocks this is the place where it is.
DEINT = [0, 13, 10, 7, 4, 1, 14, 11, 8, 5, 2, 15, 12, 9, 6, 3,
         16, 29, 26, 23, 20, 17, 30, 27, 24, 21, 18, 31, 28, 25, 22, 19]


def deinterleave5(b):
    """The sector at which block b is stored. Only the low five bits
    change."""
    return DEINT[b & 31] + (b & ~31)


def checksum(b):
    """DC42's checksum: add each 16-bit word and rotate the 32-bit sum right
    by one bit."""
    s = 0
    for i in range(0, len(b) - 1, 2):
        s = (s + ((b[i] << 8) | b[i + 1])) & 0xffffffff
        s = ((s >> 1) | (s << 31)) & 0xffffffff
    return s


def to_dc42(raw, name='-lisarun hd-'):
    """Makes a DC42 file out of raw blocks: tags and data are taken apart and
    put in their places, with a header in front."""
    n = len(raw) // BLOCK
    if n % 32:
        raise SystemExit('%d blocks: a hard disk image has a multiple of 32' % n)
    data = bytearray(n * DATA)
    tags = bytearray(n * TAG)
    for b in range(n):
        s = deinterleave5(b)
        blk = raw[b * BLOCK:(b + 1) * BLOCK]
        tags[s * TAG:(s + 1) * TAG] = blk[:TAG]
        data[s * DATA:(s + 1) * DATA] = blk[TAG:]
    # The header: a name of up to 63 characters with its length, the sizes,
    # the checksums, and a mark at the end. The first tag does not count for
    # the checksum.
    nm = name.encode('latin-1')[:63]
    hdr = bytes([len(nm)]) + nm + bytes(63 - len(nm))
    hdr += struct.pack('>IIII', len(data), len(tags), checksum(data), checksum(tags[TAG:]))
    hdr += bytes([93, 0x93, 1, 0])
    return hdr + bytes(data) + bytes(tags)


def to_raw(img):
    """Makes raw blocks out of a DC42 file. A file without tags gets empty
    ones."""
    ds, ts = struct.unpack('>II', img[64:72])
    if img[82:84] != b'\x01\x00' or ds % DATA:
        raise SystemExit('not a DC42 image')
    n = ds // DATA
    if ts not in (0, n * TAG):
        raise SystemExit('%d tag bytes for %d blocks: not a hard disk image' % (ts, n))
    data = img[HDR:HDR + ds]
    tags = img[HDR + ds:HDR + ds + ts]
    out = bytearray(n * BLOCK)
    for b in range(n):
        s = deinterleave5(b)
        if ts:
            out[b * BLOCK:b * BLOCK + TAG] = tags[s * TAG:(s + 1) * TAG]
        out[b * BLOCK + TAG:(b + 1) * BLOCK] = data[s * DATA:(s + 1) * DATA]
    return bytes(out)


def main(a):
    """The command line."""
    if len(a) >= 4 and a[1] == 'to-dc42':
        raw = open(a[2], 'rb').read()
        open(a[3], 'wb').write(to_dc42(raw, a[4] if len(a) > 4 else '-lisarun hd-'))
    elif len(a) == 4 and a[1] == 'to-raw':
        open(a[3], 'wb').write(to_raw(open(a[2], 'rb').read()))
    elif len(a) == 3 and a[1] == 'info':
        # Say which of the two forms the file has, and check the sums of a
        # DC42 image.
        img = open(a[2], 'rb').read()
        if len(img) >= HDR and img[82:84] == b'\x01\x00':
            ds, ts, dc, tc = struct.unpack('>IIII', img[64:80])
            print('DC42 "%s": %d blocks, %d tag bytes a block; data checksum %s, tag checksum %s'
                  % (img[1:1 + img[0]].decode('latin-1'), ds // DATA, ts // max(ds // DATA, 1),
                     'ok' if dc == checksum(img[HDR:HDR + ds]) else 'BAD',
                     'ok' if tc == checksum(img[HDR + ds + TAG:HDR + ds + ts]) else 'BAD'))
        else:
            print('raw: %d blocks of 532 bytes' % (len(img) // BLOCK))
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
