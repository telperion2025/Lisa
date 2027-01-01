"""The ROM similarity check (scripts/rom-similarity.py, docs/synthetic-roms.md
section 9): it passes independent code and an independent font, and fails
a routine copied from boot ROM H, the same routine re-addressed, a shared
string and a font taken from Apple's.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE)."""
import importlib.util
import io
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from lisa_emu import Asm68k  # noqa: E402
from lisa_emu.tools.disasm import disassemble_68k  # noqa: E402

# The name of the script has dashes in it, so a plain import does not work.
spec = importlib.util.spec_from_file_location(
    "rom_similarity", ROOT / "scripts" / "rom-similarity.py")
rs = importlib.util.module_from_spec(spec)
sys.modules["rom_similarity"] = rs
spec.loader.exec_module(rs)

# An independent program, written for this test: fill, copy, a CRC-16, a
# string length, a word sum and a delay loop.
INDEPENDENT = [
    "START:", "MOVE #$2700,SR", "LEA $20000,A7",
    "LEA $1000,A0", "MOVE.W #255,D1", "MOVEQ #-1,D0",
    "FILL:", "MOVE.L D0,(A0)+", "DBRA D1,FILL",
    "LEA $1000,A0", "LEA $3000,A1", "MOVE.W #127,D1",
    "COPY:", "MOVE.W (A0)+,(A1)+", "DBRA D1,COPY",
    "LEA TEXT(PC),A0", "BSR STRLEN", "MOVE.W D0,$4000",
    "LEA $3000,A0", "MOVE.W #63,D2", "BSR CRC16",
    "MOVE.W D0,$4002", "LEA $3000,A0", "MOVEQ #31,D1", "BSR SUMW",
    "MOVE.L D0,$4004", "MOVE.L #50000,D3",
    "WAIT:", "SUBQ.L #1,D3", "BNE.B WAIT", "STOP #$2700",
    "STRLEN:", "MOVEA.L A0,A1",
    "SL1:", "TST.B (A1)+", "BNE.B SL1", "SUBA.L A0,A1", "MOVE.L A1,D0",
    "SUBQ.L #1,D0", "RTS",
    "CRC16:", "MOVE.W #$FFFF,D0",
    "CB:", "MOVE.B (A0)+,D1", "LSL.W #8,D1", "EOR.W D1,D0", "MOVEQ #7,D4",
    "CBIT:", "ADD.W D0,D0", "BCC.B CNX", "EORI.W #$1021,D0",
    "CNX:", "DBRA D4,CBIT", "DBRA D2,CB", "RTS",
    "SUMW:", "MOVEQ #0,D0", "MOVEQ #0,D5",
    "SW1:", "MOVE.W (A0)+,D5", "ADD.L D5,D0", "DBRA D1,SW1", "RTS",
    "TEXT:",
]
TEXT = b"Independent test program, not from any ROM\0"


def independent() -> bytes:
    """The program with its text, and with an even length."""
    obj, _, _ = Asm68k().assemble(INDEPENDENT, 0)
    return bytes(obj) + TEXT + b"\0" * (len(TEXT) & 1)


def font8x8(chars: str) -> bytes:
    """Glyphs from pascal/src/font8x8.inc (public domain), leftmost dot
    in bit 7 as the ROM fonts have it."""
    src = (ROOT / "pascal" / "src" / "font8x8.inc").read_text()
    # The font file has eight numbers for each character, beginning with the
    # space.
    rows = re.findall(r"\((\$[0-9A-F]{2}(?:,\s*\$[0-9A-F]{2}){7})\)", src)
    out = bytearray()
    for ch in chars:
        for x in rows[ord(ch) - 32].split(","):
            # Turn the bits round, because this font has the leftmost dot in
            # bit 0.
            out.append(int(format(int(x.strip()[1:], 16), "08b")[::-1], 2))
    return bytes(out)


def xenix_font(chars: str) -> bytes:
    """Glyphs from scripts/xenix-font.txt (10 rows each), which follow
    Apple's boot ROM font: the check must catch them."""
    glyphs = {}
    for line in (ROOT / "scripts" / "xenix-font.txt").read_text("latin-1").splitlines():
        hexrows, _, ch = line.partition(" ")
        if len(hexrows) == 20 and ch:
            # The first line for a character counts.
            glyphs.setdefault(ch[0], bytes.fromhex(hexrows))
    return b"".join(glyphs[c] for c in chars)


# What the candidates are compared with. Read once, as it is used by every
# test.
ROM_H = next(r for r in rs.references(["boot H"])).data
REFS = rs.references()


def run(cand: bytes, cmap: dict | None = None) -> tuple[bool, str]:
    """Runs the check and gives its result and its report."""
    out = io.StringIO()
    ok = rs.check(cand, cmap or {}, REFS, out)
    return ok, out.getvalue()


def section(report: str, n: int) -> str:
    """The part of the report with that number."""
    return report.split(f"\n{n}. ", 1)[1].split("\n\n", 1)[0]


class TestRomSimilarity(unittest.TestCase):
    def test_reference_fonts_hold_letters(self):
        # every font range holds the 'A' glyph and the next digit-or-letter
        byname = {r.name: r.data for r in REFS}
        # The rows of the letter A as Apple drew it.
        a6 = bytes([0x30, 0x48, 0x84, 0xFC, 0x84, 0x84])
        for name, start, end, h in rs.REF_FONTS:
            self.assertIn(a6, byname[name][start:end], name)

    def test_independent_program_passes(self):
        ok, report = run(independent())
        self.assertTrue(ok, report)
        self.assertIn("before the idiom list: 0", report)

    def test_copied_routine_fails_bytes_and_code(self):
        # 100 bytes of Apple's code after the program.
        cand = independent() + ROM_H[0xF6:0xF6 + 100]
        ok, report = run(cand)
        self.assertFalse(ok)
        self.assertIn("FAIL 100 bytes", section(report, 1))
        self.assertIn("FAIL candidate", section(report, 2))

    def test_readdressed_copy_fails_code_only(self):
        # Take those lines apart again and move all addresses, so that the
        # bytes are different and the code is still the same.
        lines = [t for _, _, t in disassemble_68k(bytearray(ROM_H), 0xF6, 22)]
        bumped = [re.sub(r"\$([0-9A-F]+)",
                         lambda m: "$%X" % (int(m.group(1), 16) + 0x22), t)
                  for t in lines]
        obj, _, _ = Asm68k().assemble(bumped, 0xF6)
        self.assertNotEqual(bytes(obj), ROM_H[0xF6:0xF6 + len(obj)])
        ok, report = run(independent() + bytes(obj))
        self.assertFalse(ok)
        self.assertNotIn("FAIL", section(report, 1))
        self.assertIn("FAIL candidate", section(report, 2))

    def test_exception_range_allows_interface_bytes(self):
        base = independent()
        cand = base + ROM_H[0xF6:0xF6 + 100]
        # The same copy, but this range is allowed.
        cmap = {"exceptions": [[len(base), len(cand), "test"]]}
        ok, report = run(cand, cmap)
        self.assertTrue(ok, report)

    def test_shared_string_fails(self):
        # The first text in the ROM with at least 14 characters.
        text = re.search(rb"[A-Za-z][\x20-\x7e]{13,}", ROM_H).group()
        ok, report = run(independent() + text + b"\0")
        self.assertFalse(ok)
        self.assertIn("FAIL", section(report, 3))

    def test_independent_font_passes_apple_derived_font_fails(self):
        # Letters whose shape gives a designer some freedom.
        chars = "0123456789ABCDEFGHKMPRSWX?"
        ok, report = run(font8x8(chars), {"font": {
            "offset": 0, "height": 8, "count": len(chars), "chars": chars}})
        self.assertTrue(ok, report)
        ok, report = run(xenix_font(chars), {"font": {
            "offset": 0, "height": 10, "count": len(chars), "chars": chars}})
        self.assertFalse(ok)
        self.assertIn("FAIL glyph", section(report, 4))


if __name__ == "__main__":
    unittest.main()
