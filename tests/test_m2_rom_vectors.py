import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.machine import interleave_rom_pairs
from lisa_emu.tools.disasm import disassemble_68k

class TestLisa2BootROM(unittest.TestCase):
    def test_reset_vectors_and_entry_disasm(self):
        root = Path(__file__).resolve().parents[1]
        lo = root / 'images/roms/lisa/lisa2_boot_lo_H.bin'
        hi = root / 'images/roms/lisa/lisa2_boot_hi_H.bin'
        if not lo.exists() or not hi.exists():
            self.skipTest('Lisa 2 boot ROM H not present')
        # The two chips hold every other byte each.
        img = interleave_rom_pairs(lo.read_bytes(), hi.read_bytes())
        self.assertEqual(len(img), 16384)
        # The first long is the stack pointer, the second the start address.
        ssp = int.from_bytes(img[0:4], 'big')
        pc = int.from_bytes(img[4:8], 'big')
        self.assertEqual(ssp, 0x00000480)
        self.assertEqual(pc, 0x00FE00F6)
        # Disassemble entry point (mapped at 0xFE0000)
        bus = bytearray(0x1000000)
        bus[0xFE0000:0xFE0000+len(img)] = img
        rows = disassemble_68k(bus, pc, 8)
        texts = [r[2] for r in rows]
        # Known first instructions from ROM H reset entry
        self.assertIn('MOVE.W', texts[0])
        self.assertTrue(any('CMPI.W' in t for t in texts))

if __name__ == '__main__':
    unittest.main()
