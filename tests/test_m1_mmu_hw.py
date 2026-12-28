"""MMU follows the confirmed hardware rules (docs/research/hardware-notes.md):
12 significant SORG bits, 21-bit (2 MB) main-memory bus, and I/O kept in its
own space so it never claims main-memory addresses."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k, LisaMMU
from lisa_emu.core.via import LisaIO


class TestSorgAndWrap(unittest.TestCase):
    def test_only_low_12_sorg_bits_are_used(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 1, sorg=0xF010, slim=0x0700)
        # 0xF010 & 0xFFF = 0x010 -> base 0x2000
        self.assertEqual(mmu.translate(0x020004), 0x002004)
        # the register still reads back the full word that was written
        self.assertEqual(mmu.get_regs(0, 1)[0], 0xF010)

    def test_main_memory_wraps_at_2mb(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 2, sorg=0x0FFF, slim=0x0700)  # base 0x1FFE00
        self.assertEqual(mmu.translate(0x040000), 0x1FFE00)
        self.assertEqual(mmu.translate(0x040200), 0x000000)  # past 2 MB -> wraps

    def test_workshop_loader_handler_mapping(self):
        # Workshop 3.0 loader sets seg $54 to SORG $FFF4: logical $A84000 is
        # physical $2800 (where its TRAP #6 handler lives).
        mmu = LisaMMU(setup=False)
        # The origin is so high that the sum goes past 2 MB, and starts again
        # at 0.
        mmu.set_regs(0, 0x54, sorg=0xFFF4, slim=0x0700)
        self.assertEqual(mmu.translate(0xA84000), 0x002800)

    def test_memory_never_lands_in_io_or_rom_space(self):
        mmu = LisaMMU(setup=False)
        # Whatever the origin is, memory stays below 2 MB.
        for sorg in (0x0000, 0x0FFF, 0x7E00, 0xFFFF):
            mmu.set_regs(0, 3, sorg=sorg, slim=0x0700)
            for off in (0, 0x1FFFF):
                self.assertLess(mmu.translate((3 << 17) + off), 0x200000)


class TestIOSpace(unittest.TestCase):
    def test_io_segment_maps_to_io_space(self):
        mmu = LisaMMU(setup=False)
        # Code 9 is I/O.
        mmu.set_regs(0, 0x7E, sorg=0x0000, slim=0x0900)
        self.assertEqual(mmu.translate(0xFCD901), 0xFCD901)

    def test_special_segment_maps_to_rom_space(self):
        mmu = LisaMMU(setup=False)
        # Code $F is the special segment.
        mmu.set_regs(0, 0x7F, sorg=0x0000, slim=0x0F00)
        self.assertEqual(mmu.translate(0xFE00F6), 0xFE00F6)

    def test_lisa_io_ignores_main_memory_addresses(self):
        io = LisaIO()
        # These addresses are like those of the I/O chips, but in main memory.
        for phys in (0x00C000, 0x00C100, 0x00D901, 0x00DD81, 0x0CD902, 0x0FFFFF):
            self.assertIsNone(io.read(phys, 1), hex(phys))
            self.assertFalse(io.write(phys, 1, 0x55), hex(phys))
        self.assertIsNotNone(io.read(0xFCD901, 1))  # VIA1 in I/O space

    def test_ram_at_e010_is_not_an_mmu_control_port(self):
        # Writing RAM at $E010 must store a byte, not turn setup mode on.
        # With setup off this is plain memory.
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x0700)
        mem = bytearray(0x100000)
        code, _, _ = Asm68k().assemble([
            "MOVE.B #$5A,$00E010",
            "MOVE.B $00E010,D0",
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000 + len(code)] = code
        cpu = Emu68k(mem, lisa_mmu=mmu)
        d0 = cpu.run(0x1000)
        self.assertEqual(d0 & 0xFF, 0x5A)
        # And setup must still be off.
        self.assertFalse(mmu.setup)


if __name__ == "__main__":
    unittest.main()
