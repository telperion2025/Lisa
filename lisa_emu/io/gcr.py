"""Sony 3.5" GCR (6-and-2) sector coding, as the Lisa's disk controller
writes it (M3). Reference for pascal/src/gcr.pas; the two are checked
against each other by tests/test_m3_gcr.py.

Source [C]: the Lisa I/O ROM 88 6504 source (images/roms/lisa_rom_collection/
Lisa_IO_ROM_88_Sources.zip): TABLES (Nibl, the 64 disk codes), CRECKSUM
(the 3-byte running checksum over the 524-byte buffer), PRENIB/FR3TO1 (the
top two bits of three bytes in one code), NEWRWADDR (address field: marks
D5 AA 96, track, sector, side, format, checksum, DE AA), WRITE16 (data
field: D5 AA AD, the sector number, the data, DE AA), VAR (format byte 2
one-sided, $22 two-sided), FORMAT (2:1 interleave).

A sector is 524 bytes: the 12-byte tag then the 512 data bytes. They are
coded 3 bytes at a time into 4 codes (the last group has 2 bytes and 3
codes): 175 groups, 699 codes, then 4 codes of checksum.
"""
from __future__ import annotations

# The 64 codes. All have their top bit set and never more than two 0 bits in a
# row, which is as much as the drive can follow. Six bits of data become one
# of them.
NIBL = (
    0x96, 0x97, 0x9A, 0x9B, 0x9D, 0x9E, 0x9F, 0xA6, 0xA7, 0xAB, 0xAC, 0xAD,
    0xAE, 0xAF, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB9, 0xBA, 0xBB, 0xBC,
    0xBD, 0xBE, 0xBF, 0xCB, 0xCD, 0xCE, 0xCF, 0xD3, 0xD6, 0xD7, 0xD9, 0xDA,
    0xDB, 0xDC, 0xDD, 0xDE, 0xDF, 0xE5, 0xE6, 0xE7, 0xE9, 0xEA, 0xEB, 0xEC,
    0xED, 0xEE, 0xEF, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF9, 0xFA, 0xFB,
    0xFC, 0xFD, 0xFE, 0xFF,
)
DENIBL = {v: i for i, v in enumerate(NIBL)}  # and back, from code to six bits

# The marks can not appear in data, since $D5 and $AA are not among the codes.
ADDR_MARK = (0xD5, 0xAA, 0x96)
DATA_MARK = (0xD5, 0xAA, 0xAD)
BIT_SLIP = (0xDE, 0xAA)
SECTOR_BYTES = 524                      # 12 of tag and 512 of data
DATA_CODES = 699                      # what they become, without the checksum


class GCRError(ValueError):
    """A field that cannot be read: a wrong mark, code or checksum."""
    pass


def encode_address(track: int, sector: int, side: int, fmt: int = 0x02) -> bytes:
    """Address field. side is 0 or 1; the side byte carries it in bit 5
    and track bit 6 in bit 0."""
    t = track & 0x3F
    s = (0x20 if side else 0) | ((track >> 6) & 1)
    ck = t ^ sector ^ s ^ fmt  # the checksum is just all of them, exclusive or
    body = [t, sector, s, fmt, ck]
    return bytes(ADDR_MARK) + bytes(NIBL[v & 0x3F] for v in body) + bytes(BIT_SLIP)


def decode_address(codes: bytes) -> tuple[int, int, int, int]:
    """(track, sector, side, format) from an address field."""
    if tuple(codes[:3]) != ADDR_MARK or tuple(codes[8:10]) != BIT_SLIP:
        raise GCRError("address marks")
    try:
        t, sec, s, fmt, ck = (DENIBL[c] for c in codes[3:8])
    except KeyError:
        raise GCRError("invalid code in address field")
    if t ^ sec ^ s ^ fmt ^ ck:
        raise GCRError("address checksum")
    return t | ((s & 1) << 6), sec, 1 if s & 0x20 else 0, fmt


def encode_data(sector: int, buf: bytes) -> bytes:
    """Data field: the marks, the sector's number, and 524 bytes (tag, then
    data) coded with their checksum."""
    if len(buf) != SECTOR_BYTES:
        raise ValueError("a sector is 524 bytes (tag + data)")
    out = bytearray(DATA_MARK)
    out.append(NIBL[sector & 0x3F])
    # The three running checksums. They are also mixed into the data, so that
    # a mistake spoils everything after it.
    ca = cb = cc = 0
    # Three bytes at a time; the last group has only two.
    for i in range(0, SECTOR_BYTES, 3):
        va = buf[i]
        vb = buf[i + 1]
        last = i + 2 >= SECTOR_BYTES
        vc = 0 if last else buf[i + 2]
        cc = (cc << 1) | (cc >> 7)     # rotate left: bit 7 to bit 0 and carry
        carry = cc & 1
        cc &= 0xFF
        # Each sum passes its carry to the next.
        s = ca + va + carry
        ca = s & 0xFF
        va ^= cc
        s = cb + vb + (s >> 8)
        cb = s & 0xFF
        vb ^= ca
        if not last:
            s = cc + vc + (s >> 8)
            cc = s & 0xFF
            vc ^= cb
        # The top two bits of the three bytes go together into a code of their
        # own, in front of the lower six bits of each.
        hi = ((va >> 2) & 0x30) | ((vb >> 4) & 0x0C) | ((vc >> 6) & 0x03)
        out.append(NIBL[hi])
        out.append(NIBL[va & 0x3F])
        out.append(NIBL[vb & 0x3F])
        if not last:
            out.append(NIBL[vc & 0x3F])
    # The checksums are coded in the same way.
    hi = ((ca >> 2) & 0x30) | ((cb >> 4) & 0x0C) | ((cc >> 6) & 0x03)
    out += bytes((NIBL[hi], NIBL[ca & 0x3F], NIBL[cb & 0x3F], NIBL[cc & 0x3F]))
    out += bytes(BIT_SLIP)
    return bytes(out)


def decode_data(codes: bytes) -> tuple[int, bytes]:
    """(sector, 524 bytes) from a data field; raises GCRError on a bad
    mark, code or checksum."""
    if tuple(codes[:3]) != DATA_MARK:
        raise GCRError("data marks")
    n = 4 + DATA_CODES + 4
    if len(codes) < n + 2 or tuple(codes[n:n + 2]) != BIT_SLIP:
        raise GCRError("data end marks")
    try:
        sector = DENIBL[codes[3]]
        v = [DENIBL[c] for c in codes[4:n]]
    except KeyError:
        raise GCRError("invalid code in data field")
    out = bytearray()
    # Undo it in the same order: the running sums are worked out from the
    # bytes as they come out.
    ca = cb = cc = 0
    p = 0
    while len(out) < SECTOR_BYTES:
        last = len(out) + 2 >= SECTOR_BYTES
        hi = v[p]
        va = v[p + 1] | ((hi << 2) & 0xC0)
        vb = v[p + 2] | ((hi << 4) & 0xC0)
        vc = 0 if last else v[p + 3] | ((hi << 6) & 0xC0)
        p += 3 if last else 4
        cc = (cc << 1) | (cc >> 7)
        carry = cc & 1
        cc &= 0xFF
        va ^= cc
        s = ca + va + carry
        ca = s & 0xFF
        vb ^= ca
        s = cb + vb + (s >> 8)
        cb = s & 0xFF
        out.append(va)
        out.append(vb)
        if not last:
            vc ^= cb
            s = cc + vc + (s >> 8)
            cc = s & 0xFF
            out.append(vc)
    # What is left are the four codes of the checksum.
    hi = v[p]
    if (v[p + 1] | ((hi << 2) & 0xC0), v[p + 2] | ((hi << 4) & 0xC0),
            v[p + 3] | ((hi << 6) & 0xC0)) != (ca, cb, cc):
        raise GCRError("data checksum")
    return sector, bytes(out)
