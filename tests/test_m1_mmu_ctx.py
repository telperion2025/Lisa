"""MMU context switching with CPU (control-port + data mapping)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k, LisaMMU

class TestMMUContextCPU(unittest.TestCase):
    def test_context_bits_switch_user_mapping_only(self):
        mmu = LisaMMU(setup=True, context=0)
        # seg0 identity in both contexts (code/data/stack area)
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x0700)
        mmu.set_regs(1, 0, sorg=0x0000, slim=0x0700)
        # seg126 as I/O space with SORG=0 (as ROM H sets it), both contexts:
        # logical 0xFC0000+off -> I/O space 0xFC0000+off
        mmu.set_regs(0, 126, sorg=0x0000, slim=0x0900)
        mmu.set_regs(1, 126, sorg=0x0000, slim=0x0900)
        # seg1 mapped differently per context
        mmu.set_regs(0, 1, sorg=0x0010, slim=0x0700)  # ctx0: seg1 -> phys 0x2000
        mmu.set_regs(1, 1, sorg=0x0020, slim=0x0700)  # ctx1: seg1 -> phys 0x4000
        mem = bytearray(0x100000)
        mem[0x2000 + 0x10:0x2000 + 0x14] = (0x11111111).to_bytes(4, 'big')
        mem[0x4000 + 0x10:0x4000 + 0x14] = (0x22222222).to_bytes(4, 'big')
        code, _, _ = Asm68k().assemble([
            "TST.B $00FCE010",   # setup on
            "TST.B $00FCE00A",   # SEG1 on -> ctx1 selected
            "TST.B $00FCE012",   # setup off
            "MOVE.L $020010,D1", # supervisor: still ctx0 -> 0x11111111
            "ANDI #$DFFF,SR",    # drop to user mode
            "MOVE.L $020010,D0", # user: ctx1 -> 0x22222222
            "ADD.L D1,D0",
            "TRAP #0",           # back to supervisor to stop
        ], 0x5000)  # A14 set: translated through seg0 even in setup mode
        mem[0x5000:0x5000 + len(code)] = code
        stop, _, _ = Asm68k().assemble(["STOP #$2700"], 0x5400)
        mem[0x5400:0x5400 + len(stop)] = stop
        mem[0x80:0x84] = (0x5400).to_bytes(4, 'big')  # TRAP #0 vector
        emu = Emu68k(mem, lisa_mmu=mmu)
        # The sum of both values shows that each mode used its own map.
        self.assertEqual(emu.run(0x5000), 0x33333333)

class TestIOSegment(unittest.TestCase):
    def test_io_segment_with_sorg_zero_reaches_control_ports(self):
        mmu = LisaMMU(setup=False, context=0)
        # ROM H maps seg126 as I/O ($0900) with SORG=0.
        mmu.set_regs(0, 126, sorg=0x0000, slim=0x0900)
        # logical 0xFCE010 -> I/O space 0xFCE010
        self.assertEqual(mmu.translate(0x00FCE010), 0x00FCE010)

if __name__ == "__main__":
    unittest.main()
