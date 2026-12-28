"""Main-memory population (for ROM MEMSIZ) and 68000 bit ops on Dn."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k
from lisa_emu.machine import Machine
from lisa_emu.core.via import VIA6522


class TestUnpopulatedRAM(unittest.TestCase):
    def test_installed_ram_stores_and_missing_ram_does_not(self):
        m = Machine("lisa2", ram_bytes=1024 * 1024, use_mmu=True)
        cpu = m.cpu
        m.mmu.setup = False
        m.mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)    # logical 0 -> phys 0
        m.mmu.set_regs(0, 8, sorg=0x800, slim=0x0700)    # logical $100000 -> phys $100000
        cpu._write(0x0010, 4, 0xA55A5AA5)
        cpu._write(0x100010, 4, 0xA55A5AA5)
        self.assertEqual(cpu._read(0x0010, 4), 0xA55A5AA5)
        # No RAM at 1 MB on a 1 MB machine: write lost, reads all ones,
        # so the ROM's write/readback sizing stops at 1 MB.
        self.assertEqual(cpu._read(0x100010, 4), 0xFFFFFFFF)

    def test_two_megabytes_fills_the_bus(self):
        m = Machine("lisa2", ram_bytes=2 * 1024 * 1024, use_mmu=True)
        m.mmu.setup = False
        # With 2 MB there is memory at the same address.
        m.mmu.set_regs(0, 8, sorg=0x800, slim=0x0700)
        m.cpu._write(0x100010, 2, 0x1234)
        self.assertEqual(m.cpu._read(0x100010, 2), 0x1234)


def _run(lines):
    """Runs the lines with a STOP after them, and gives D0."""
    code, _, _ = Asm68k().assemble(lines + ["STOP #$2700"], 0x1000)
    mem = bytearray(0x10000)
    mem[0x1000:0x1000 + len(code)] = code
    return Emu68k(mem).run(0x1000)


class TestBitOpsOnDataRegister(unittest.TestCase):
    # Dn is a 32-bit operand (bit number mod 32); the Workshop loader's MMU
    # handler uses BTST #9/#10,D2 to pick SEG1/SEG2.
    def test_btst_static_high_bit(self):
        self.assertEqual(_run(["MOVE.L #$200,D2", "BTST #9,D2",
                               # The last lines leave only the Z bit in D0.
                               "MOVE SR,D0", "ANDI.L #4,D0"]), 0)  # Z clear

    def test_btst_dynamic_high_bit(self):
        self.assertEqual(_run(["MOVE.L #$200,D2", "MOVEQ #9,D1", "BTST D1,D2",
                               "MOVE SR,D0", "ANDI.L #4,D0"]), 0)

    def test_bset_bit_31(self):
        # Bit 31 only exists in a register, not in a byte.
        self.assertEqual(_run(["MOVEQ #0,D0", "BSET #31,D0"]), 0x80000000)

    def test_bclr_keeps_upper_bits(self):
        self.assertEqual(_run(["MOVE.L #$12345678,D0", "BCLR #3,D0"]), 0x12345670)


class TestCopsReadyStub(unittest.TestCase):
    def test_off_by_default(self):
        # Bit 6 says that the COPS is ready. Twelve reads always give the
        # same.
        via = VIA6522("VIA2")
        self.assertEqual({via.read(0) & 0x40 for _ in range(12)}, {0})

    def test_toggles_when_enabled(self):
        via = VIA6522("VIA2")
        via.cops_ready_stub = True
        # With the stand-in it changes now and then, so that a loop waiting
        # for either value ends.
        self.assertEqual({via.read(0) & 0x40 for _ in range(12)}, {0, 0x40})


if __name__ == "__main__":
    unittest.main()
