"""ProFile/Widget hard-disk image scaffold (M4).

Grounded in:
- images/source/Lisa_Source/LISA_OS/OS/SOURCE-PROFILEASM.TEXT.unix.txt
  (parallel-port command/handshake, RD/WR data 512 bytes, spare table 512 bytes)
- docs/research/m0-5-9-os-source-map.md (Profile/Widget notes)

This is a block-image scaffold only; no parallel-port protocol emulation yet.
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

SECTOR_SIZE = 512

# Common sizes (bytes). [TBD verify exact geometry against Lisa FAQ/hardware refs]
PROFILE_5MB_BYTES = 5 * 1024 * 1024
WIDGET_10MB_BYTES = 10 * 1024 * 1024

# PROFILEASM command opcodes (partial, evidence from SOURCE-PROFILEASM.TEXT.unix.txt)
# $00 read, $02 write, $04 write+verify? (TBD), $06/07/08 status/handshake,
# $0D read spare table (S60: $120D), $0E write spare table (S62: $160E), etc.
PROFILE_CMD_READ = 0x00
PROFILE_CMD_WRITE = 0x02
PROFILE_CMD_READ_SPARE = 0x0D
PROFILE_CMD_WRITE_SPARE = 0x0E


@dataclass
class BlockDeviceImage:
    """A disk image in memory as a row of blocks, numbered from 0 (the
    lba)."""
    name: str
    data: bytearray
    sector_size: int = SECTOR_SIZE
    read_only: bool = False

    @property
    def size_bytes(self) -> int:
        """The size of the whole image."""
        return len(self.data)

    @property
    def block_count(self) -> int:
        """The number of blocks."""
        return len(self.data) // self.sector_size

    def read_block(self, lba: int) -> bytes:
        """One block. Raises ValueError outside the disk."""
        if lba < 0 or lba >= self.block_count:
            raise ValueError(f"block out of range: {lba}")
        off = lba * self.sector_size
        return bytes(self.data[off:off + self.sector_size])

    def write_block(self, lba: int, payload: bytes) -> None:
        """Replaces one block, in memory only. The payload has to be exactly
        one block."""
        if self.read_only:
            raise PermissionError("image is read-only")
        if len(payload) != self.sector_size:
            raise ValueError("payload must be one sector")
        if lba < 0 or lba >= self.block_count:
            raise ValueError(f"block out of range: {lba}")
        off = lba * self.sector_size
        self.data[off:off + self.sector_size] = payload


def load_raw_block_image(path: str | Path, sector_size: int = SECTOR_SIZE, read_only: bool = False) -> BlockDeviceImage:
    """Reads an image file that has nothing but the blocks in it."""
    p = Path(path)
    data = bytearray(p.read_bytes())
    if len(data) % sector_size != 0:
        raise ValueError(f"image size not sector-aligned: {len(data)}")
    return BlockDeviceImage(name=p.name, data=data, sector_size=sector_size, read_only=read_only)


class ProFileDrive:
    """Minimal ProFile/Widget block device scaffold (M4)."""

    def __init__(self, image: BlockDeviceImage | None = None):
        self.image = image

    def insert(self, image: BlockDeviceImage) -> None:
        """Puts an image into the drive."""
        self.image = image

    def read_block(self, lba: int) -> bytes:
        """One block of the image in the drive."""
        if self.image is None:
            raise RuntimeError("no disk image inserted")
        return self.image.read_block(lba)

    def write_block(self, lba: int, payload: bytes) -> None:
        """Writes one block of the image in the drive."""
        if self.image is None:
            raise RuntimeError("no disk image inserted")
        self.image.write_block(lba, payload)
