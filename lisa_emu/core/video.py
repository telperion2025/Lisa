"""Lisa video scaffold (M2).

[C] 720x364 visible pixels, 1bpp. [S] 60Hz refresh.
[TBD] exact physical frame buffer base, stride/padding, and video page register
behavior (verify against OS source / hardware notes).
"""
from __future__ import annotations

WIDTH = 720
HEIGHT = 364
BYTES_PER_LINE_VISIBLE = WIDTH // 8  # 90
FRAME_BYTES_VISIBLE = BYTES_PER_LINE_VISIBLE * HEIGHT  # 32760


class Video:
    """The picture as one bit for each dot, the leftmost dot in a byte's top
    bit. A 1 is black on the Lisa's screen."""
    def __init__(self) -> None:
        self.width = WIDTH
        self.height = HEIGHT
        self.framebuffer = bytearray(FRAME_BYTES_VISIBLE)
        self.page = 0  # [TBD] video page register semantics

    def clear(self, value: int = 0x00) -> None:
        """Fills the picture with one byte, 0 for white."""
        self.framebuffer[:] = bytes([value & 0xFF]) * len(self.framebuffer)

    def pixel_index(self, x: int, y: int) -> tuple[int, int]:
        """Which byte and which bit of it a dot is in. Raises IndexError when
        it is not on the screen."""
        if not (0 <= x < self.width and 0 <= y < self.height):
            raise IndexError((x, y))
        byte = y * BYTES_PER_LINE_VISIBLE + (x // 8)
        bit = 7 - (x % 8)
        return byte, bit

    def set_pixel(self, x: int, y: int, on: bool = True) -> None:
        """Sets a dot, or clears it."""
        byte, bit = self.pixel_index(x, y)
        if on:
            self.framebuffer[byte] |= (1 << bit)
        else:
            self.framebuffer[byte] &= ~(1 << bit)

    def get_pixel(self, x: int, y: int) -> int:
        """1 when the dot is set, otherwise 0."""
        byte, bit = self.pixel_index(x, y)
        return (self.framebuffer[byte] >> bit) & 1
