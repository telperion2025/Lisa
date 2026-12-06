"""Twiggy floppy scaffold (M5).

Lisa 1 uses dual Twiggy 5.25" drives. This is a placeholder scaffold only.
Real command set, encoding, and media geometry must be grounded in OS source /
LisaEm/Lisa hardware references before implementation.

Roadmap M5 notes: 871KB media format (TBD exact geometry/constants).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

# [TBD] Confirm from OS source / LisaFAQ / LisaEm. Placeholder only.
TWIGGY_MEDIA_BYTES_PLACEHOLDER = 871 * 1024


@dataclass
class TwiggyDrive:
    """Single Twiggy drive slot (M5 scaffold)."""
    name: str
    image_path: Path | None = None
    media: bytes | None = None

    def insert(self, path: str | Path) -> None:
        p = Path(path)
        self.image_path = p
        self.media = p.read_bytes()

    def eject(self) -> None:
        self.image_path = None
        self.media = None

    @property
    def present(self) -> bool:
        return self.media is not None


@dataclass
class TwiggyController:
    """Dual-drive Twiggy controller scaffold (M5)."""
    drives: list[TwiggyDrive] = field(default_factory=lambda: [TwiggyDrive("twiggy1"), TwiggyDrive("twiggy2")])

    def drive(self, index: int) -> TwiggyDrive:
        if index not in (0, 1):
            raise ValueError("Twiggy drive index must be 0 or 1")
        return self.drives[index]
