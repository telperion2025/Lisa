#!/usr/bin/env python3
"""Draws the Mac app's icon (packaging/macos/Lisa.icns) and a PNG of it.

Our own drawing: a beige 1980s desktop computer with its screen to the left
and a floppy slot to the right, the screen showing a one-bit desktop (a menu
bar, a window, two icons). No Apple artwork or logo is used.

    python3 scripts/make-mac-icon.py [OUT.icns] [OUT.png]   (needs Pillow)
"""
import sys
from PIL import Image, ImageDraw

S = 1024                                # the size of the drawing in dots


def rr(d, box, r, **kw):
    """A rectangle with round corners."""
    d.rounded_rectangle(box, r, **kw)


def draw():
    """Draws the computer. Everything is painted from back to front."""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # shadow, case, front bezel
    rr(d, (96, 214, 944, 842), 70, fill=(0, 0, 0, 70))
    rr(d, (80, 190, 930, 820), 70, fill=(222, 212, 186, 255), outline=(120, 110, 90, 255), width=10)
    rr(d, (80, 735, 930, 820), 40, fill=(200, 189, 160, 255))
    d.line((120, 735, 890, 735), fill=(150, 140, 115, 255), width=6)
    # screen: dark surround, white one-bit screen
    rr(d, (130, 245, 610, 690), 30, fill=(60, 60, 60, 255))
    sx0, sy0, sx1, sy1 = 160, 275, 580, 660
    d.rectangle((sx0, sy0, sx1, sy1), fill=(250, 250, 250, 255))
    # menu bar
    d.rectangle((sx0, sy0, sx1, sy0 + 34), fill=(250, 250, 250, 255))
    d.line((sx0, sy0 + 34, sx1, sy0 + 34), fill=(0, 0, 0, 255), width=4)
    for x in (sx0 + 22, sx0 + 92, sx0 + 162):
        d.rectangle((x, sy0 + 12, x + 46, sy0 + 22), fill=(0, 0, 0, 255))
    # a window with a striped title bar
    wx0, wy0, wx1, wy1 = sx0 + 40, sy0 + 70, sx1 - 110, sy1 - 60
    d.rectangle((wx0 + 10, wy0 + 10, wx1 + 10, wy1 + 10), fill=(0, 0, 0, 255))
    d.rectangle((wx0, wy0, wx1, wy1), fill=(255, 255, 255, 255), outline=(0, 0, 0, 255), width=5)
    for y in range(wy0 + 8, wy0 + 40, 8):
        d.line((wx0 + 6, y, wx1 - 6, y), fill=(0, 0, 0, 255), width=3)
    d.line((wx0, wy0 + 44, wx1, wy0 + 44), fill=(0, 0, 0, 255), width=5)
    for i, y in enumerate(range(wy0 + 70, wy1 - 20, 34)):
        d.rectangle((wx0 + 24, y, wx1 - 40 - (i % 3) * 40, y + 12), fill=(0, 0, 0, 255))
    # two desktop icons on the right of the screen
    for y in (sy0 + 80, sy0 + 200):
        d.rectangle((sx1 - 80, y, sx1 - 30, y + 60), fill=(255, 255, 255, 255), outline=(0, 0, 0, 255), width=4)
        d.line((sx1 - 70, y + 20, sx1 - 40, y + 20), fill=(0, 0, 0, 255), width=4)
    # floppy drive: slot and light
    rr(d, (650, 320, 880, 560), 20, fill=(210, 199, 172, 255), outline=(150, 140, 115, 255), width=6)
    rr(d, (675, 420, 855, 446), 10, fill=(40, 40, 40, 255))
    d.ellipse((835, 500, 857, 522), fill=(90, 160, 90, 255))
    # vents
    for y in range(600, 700, 22):
        d.line((660, y, 870, y), fill=(170, 160, 135, 255), width=8)
    return im


def main():
    """Saves the drawing as a PNG and as an icon in all sizes."""
    icns = sys.argv[1] if len(sys.argv) > 1 else "packaging/macos/Lisa.icns"
    png = sys.argv[2] if len(sys.argv) > 2 else "packaging/macos/Lisa-icon.png"
    im = draw()
    im.save(png)
    im.save(icns, sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    print("wrote", icns, "and", png)


if __name__ == "__main__":
    main()
