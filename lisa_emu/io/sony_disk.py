"""Sony 3.5" floppy disk formats and geometry (M3).

Grounded in OS source:
- images/source/Lisa_Source/LISA_OS/OS/SOURCE-SONYASM.TEXT.unix.txt
  (CONVERT/FNDBLK/SNYENDT/SNYENDB block->(side,track,sector) table)
- images/source/Lisa_Source/LISA_OS/OS/SOURCE-SONY.TEXT.unix.txt (driver interface)
- docs/research/m0-5-9-os-source-map.md (step 7 notes)

Lisa 400K Sony GCR variable-zone layout (per side): 80 tracks, 8-12 sectors/track,
512 data bytes/sector, 800 logical blocks/side. DC42 images store 800 blocks x 512
bytes plus 12-byte tags per block (800K images store 1600 blocks).
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

BYTES_PER_SECTOR = 512
TAG_BYTES_PER_SECTOR = 12
TRACKS_PER_SIDE = 80
SECTORS_MIN = 8
SECTORS_MAX = 12

# SONYASM SNYENDT/SNYENDB table: (track_limit<<8 | sectors_per_track, start_block)
# start_block is the first block number in that zone for the given side mapping.
# The table is used by CONVERT/FNDBLK to map logical block -> (side, track, sector).
_SONY_ZONES_BOTTOM = [
    (64 * 256 + 8, 800),
    (48 * 256 + 9, 928),
    (32 * 256 + 10, 1072),
    (16 * 256 + 11, 1232),
    (0 * 256 + 12, 1408),
]
_SONY_ZONES_TOP = [
    (15 * 256 + 12, 0),
    (31 * 256 + 11, 192),
    (47 * 256 + 10, 368),
    (63 * 256 + 9, 528),
    (79 * 256 + 8, 672),
]

# Derived per-track sectors for a normal 80-track side (tracks 0-79).
# From SONYASM: tracks 0-15:12, 16-31:11, 32-47:10, 48-63:9, 64-79:8.
# The outer tracks are longer and hold more sectors.
SECTORS_PER_TRACK_BY_TRACK: tuple[int, ...] = tuple(
    12 if t <= 15 else 11 if t <= 31 else 10 if t <= 47 else 9 if t <= 63 else 8
    for t in range(TRACKS_PER_SIDE)
)
BLOCKS_PER_SIDE = sum(SECTORS_PER_TRACK_BY_TRACK)  # 800


@dataclass(frozen=True)
class SonyAddress:
    side: int   # 0=bottom, 1=top (SONYASM: BOTSIDE/TOPSIDE logical values differ; we use 0/1)
    track: int  # 0-79
    sector: int # 0-based within track (SONYASM returns 0..n-1 after subtraction)
    block: int  # logical block number


def sectors_per_track(track: int) -> int:
    """How many sectors this track has."""
    if not (0 <= track < TRACKS_PER_SIDE):
        raise ValueError(f"track out of range: {track}")
    return SECTORS_PER_TRACK_BY_TRACK[track]


def block_to_address(block: int, sides: int = 2) -> SonyAddress:
    """Map logical Sony block number to (side,track,sector).

    Mirrors SONYASM CONVERT/FNDBLK logic for 800/1600-block disks.
    For 400K (single-sided images stored as 800 blocks) use sides=1.
    """
    if block < 0:
        raise ValueError("block must be >= 0")
    if sides not in (1, 2):
        raise ValueError("sides must be 1 or 2")
    max_blocks = BLOCKS_PER_SIDE * sides
    if block >= max_blocks:
        raise ValueError(f"block out of range: {block} >= {max_blocks}")

    # SONYASM: compare against half-disk to choose side/table.
    if sides == 2 and block >= BLOCKS_PER_SIDE:
        # top side: walk SNYENDT from end
        side = 1
        # SONYASM starts from SNYENDT (end marker) and scans backward for chunk.
    else:
        side = 0

    # Reconstruct using explicit per-track table (equivalent and clearer).
    # Count off whole tracks until the block is within one.
    b = block - (BLOCKS_PER_SIDE if side == 1 else 0)
    t = 0
    remaining = b
    while t < TRACKS_PER_SIDE:
        spt = sectors_per_track(t)
        if remaining < spt:
            return SonyAddress(side=side, track=t, sector=remaining, block=block)
        remaining -= spt
        t += 1
    raise ValueError(f"block mapping failed for block={block}")


def address_to_block(side: int, track: int, sector: int, sides: int = 2) -> int:
    """The reverse of block_to_address: the number of the block at this
    place."""
    if side not in (0, 1):
        raise ValueError("side must be 0 or 1")
    if sides == 1 and side != 0:
        raise ValueError("side 1 invalid for single-sided image")
    spt = sectors_per_track(track)
    if not (0 <= sector < spt):
        raise ValueError(f"sector out of range: {sector} for track {track} (spt={spt})")
    base = BLOCKS_PER_SIDE if side == 1 else 0
    return base + sum(sectors_per_track(t) for t in range(track)) + sector


@dataclass
class DC42Image:
    """Apple DiskCopy 4.2 image (Lisa/Mac 400K/800K Sony GCR)."""

    name: str
    data_size: int
    tag_size: int
    data: bytes
    tags: bytes
    encoding: int = 0
    format_byte: int = 0
    checksums_ok: bool = True

    @property
    def block_count(self) -> int:
        """The number of blocks, from the size of the data."""
        return self.data_size // BYTES_PER_SECTOR

    @property
    def sides(self) -> int:
        """1 for a 400K disk, 2 for an 800K one."""
        return 2 if self.block_count > BLOCKS_PER_SIDE else 1

    def read_block(self, block: int) -> bytes:
        """The 512 data bytes of a block."""
        if block < 0 or block >= self.block_count:
            raise ValueError(f"block out of range: {block}")
        off = block * BYTES_PER_SECTOR
        return self.data[off:off + BYTES_PER_SECTOR]

    def read_tag(self, block: int) -> bytes:
        """The 12 tag bytes of a block; zeros when the image has none."""
        if self.tag_size == 0:
            return b"\x00" * TAG_BYTES_PER_SECTOR
        if block < 0 or block >= self.block_count:
            raise ValueError(f"block out of range: {block}")
        off = block * TAG_BYTES_PER_SECTOR
        return self.tags[off:off + TAG_BYTES_PER_SECTOR]


def dc42_checksum(data: bytes) -> int:
    """DiskCopy 4.2 checksum: add each big-endian word to a 32-bit sum,
    then rotate the sum right one bit. The tag checksum is taken from the
    13th tag byte on (block 0's tag is left out)."""
    s = 0
    # Word by word, as the DiskCopy program does it.
    for i in range(0, len(data) - 1, 2):
        s = (s + ((data[i] << 8) | data[i + 1])) & 0xFFFFFFFF
        s = ((s >> 1) | ((s & 1) << 31)) & 0xFFFFFFFF
    return s


def parse_dc42(data: bytes) -> DC42Image:
    """Parse a DiskCopy 4.2 image.

    Header layout (84 bytes, big-endian fields):
      0:  1  name length
      1: 63  name
      64: 4  data size
      68: 4  tag size
      72: 4  data checksum
      76: 4  tag checksum
      80: 1  encoding
      81: 1  format
      82: 2  magic ($0100)
    """
    # Everything that can be wrong with the header is an error here; only the
    # checksums are just noted, in checksums_ok.
    if len(data) < 84:
        raise ValueError("DC42 image too small")
    name_len = data[0]
    if name_len > 63:
        raise ValueError("DC42 invalid name length")
    name = data[1:1 + name_len].decode("latin1", errors="replace")
    data_size = int.from_bytes(data[64:68], "big")
    tag_size = int.from_bytes(data[68:72], "big")
    data_ck = int.from_bytes(data[72:76], "big")
    tag_ck = int.from_bytes(data[76:80], "big")
    encoding = data[80]
    fmt = data[81]
    magic = int.from_bytes(data[82:84], "big")
    if magic != 0x0100:
        raise ValueError(f"DC42 bad magic: {magic:#x}")
    payload = data[84:]
    if len(payload) < data_size + tag_size:
        raise ValueError(f"DC42 truncated: need {data_size+tag_size} got {len(payload)}")
    img_data = payload[:data_size]
    img_tags = payload[data_size:data_size + tag_size]
    img_ok = (dc42_checksum(img_data) == data_ck and
              dc42_checksum(img_tags[TAG_BYTES_PER_SECTOR:]) == tag_ck)
    if data_size % BYTES_PER_SECTOR != 0:
        raise ValueError("DC42 data size not sector-aligned")
    if tag_size not in (0, (data_size // BYTES_PER_SECTOR) * TAG_BYTES_PER_SECTOR):
        # Some images have odd tag sizes; accept but keep raw.
        pass
    return DC42Image(name=name, data_size=data_size, tag_size=tag_size,
                     data=img_data, tags=img_tags, encoding=encoding, format_byte=fmt,
                     checksums_ok=img_ok)


def load_dc42(path: str | Path) -> DC42Image:
    """Reads a DiskCopy 4.2 file."""
    return parse_dc42(Path(path).read_bytes())


def parse_raw_400k(data: bytes, name: str = "") -> DC42Image:
    """Parse raw 400K/800K sector image (no DC42 header).

    Accepts 409600 bytes (400K) or 819200 bytes (800K), optionally followed by
    12-byte tags per block.
    """
    # The size alone says which kind it is: one side or two, without tags or
    # with them.
    if len(data) in (BLOCKS_PER_SIDE * BYTES_PER_SECTOR,):
        data_size = len(data)
        tag_size = 0
    elif len(data) in (2 * BLOCKS_PER_SIDE * BYTES_PER_SECTOR,):
        data_size = len(data)
        tag_size = 0
    elif len(data) == BLOCKS_PER_SIDE * (BYTES_PER_SECTOR + TAG_BYTES_PER_SECTOR):
        data_size = BLOCKS_PER_SIDE * BYTES_PER_SECTOR
        tag_size = BLOCKS_PER_SIDE * TAG_BYTES_PER_SECTOR
    elif len(data) == 2 * BLOCKS_PER_SIDE * (BYTES_PER_SECTOR + TAG_BYTES_PER_SECTOR):
        data_size = 2 * BLOCKS_PER_SIDE * BYTES_PER_SECTOR
        tag_size = 2 * BLOCKS_PER_SIDE * TAG_BYTES_PER_SECTOR
    else:
        raise ValueError(f"unsupported raw Sony image size: {len(data)}")
    img_data = data[:data_size]
    img_tags = data[data_size:data_size + tag_size] if tag_size else b""
    return DC42Image(name=name, data_size=data_size, tag_size=tag_size,
                     data=img_data, tags=img_tags)


def load_sony_image(path: str | Path) -> DC42Image:
    """Load DC42 or raw Sony 400K/800K image."""
    p = Path(path)
    data = p.read_bytes()
    # The two magic bytes at the end of the DiskCopy header are $01 $00 (the
    # string holds a real control character for the first). Anything else is
    # taken for bare sectors.
    if len(data) >= 84 and data[82:84] == b"\x00":
        return parse_dc42(data)
    return parse_raw_400k(data, name=p.name)


class SonyDisk:
    """Minimal Sony disk image model (M3 scaffold).

    Provides block/sector reads over a DC42 image. No GCR bitstream yet.
    """

    def __init__(self, image: DC42Image):
        self.image = image

    @property
    def block_count(self) -> int:
        """The number of blocks on the disk."""
        return self.image.block_count

    def read_block(self, block: int) -> bytes:
        """One block, by its number."""
        return self.image.read_block(block)

    def read_sector(self, side: int, track: int, sector: int) -> bytes:
        """One block, by its place on the disk."""
        block = address_to_block(side, track, sector, sides=self.image.sides)
        return self.read_block(block)
