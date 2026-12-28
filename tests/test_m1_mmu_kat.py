"""M1: run KAT-style instruction sequences through the Lisa MMU."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k, LisaMMU, LisaBusError


def run_mapped(code, logical_start=0x1000, phys_base=0x4000, stack_logical=0xFF00):
    """Run code in logical segment 0 mapped to phys_base."""
    asm = Asm68k()
    obj, _, _ = asm.assemble(code, logical_start)
    mmu = LisaMMU(setup=False, context=0)
    # Map segment 0 (logical 0x000000-0x01FFFF) to phys_base
    sorg = (phys_base >> 9) & 0xFFF
    mmu.set_regs(context=0, segment=0, sorg=sorg, slim=0x0700)  # RW, full
    mem = bytearray(phys_base + 0x20000)
    phys_start = phys_base + logical_start
    mem[phys_start:phys_start+len(obj)] = obj
    # The data lands at another place in the memory than the program thinks.
    emu = Emu68k(mem, lisa_mmu=mmu)
    emu.lisa_mmu = mmu
    d0 = emu.run(logical_start)
    return emu, mem, d0, mmu, phys_base


class TestKATThroughMMU(unittest.TestCase):
    def test_alu_sequence_mapped(self):
        emu, mem, d0, mmu, base = run_mapped([
            "MOVE.L #10, D0",
            "ADD.L #5, D0",
            "SUB.L #3, D0",
            "STOP #$2700",
        ])
        # 10 + 5 - 3.
        self.assertEqual(d0, 12)

    def test_memory_roundtrip_mapped(self):
        emu, mem, d0, mmu, base = run_mapped([
            "MOVE.L #$DEADBEEF, D0",
            "MOVE.L D0, $2000",
            "CLR.L D0",
            "MOVE.L $2000, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0xDEADBEEF)
        # verify physical location got the data
        self.assertEqual(mem[base + 0x2000:base + 0x2004], b'\xDE\xAD\xBE\xEF')

    def test_branch_and_subroutine_mapped(self):
        emu, mem, d0, mmu, base = run_mapped([
            "MOVEQ #0, D0",
            "JSR SUBR",
            "BRA DONE",
            "SUBR:",
            "ADDQ.L #7, D0",
            "RTS",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 7)

    def test_movem_mapped(self):
        emu, mem, d0, mmu, base = run_mapped([
            "MOVE.L #$11111111, D1",
            "MOVE.L #$22222222, D2",
            "LEA $3000, A0",
            # Two registers there and back.
            "MOVEM.L D1-D2, (A0)",
            "CLR.L D1",
            "CLR.L D2",
            "MOVEM.L (A0), D1-D2",
            "MOVE.L D1, D0",
            "ADD.L D2, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x33333333)


class TestMMUSegmentSweep(unittest.TestCase):
    def test_all_segments_identity_mappable(self):
        """Each segment translates offset 0 to SORG*512 when mapped."""
        mmu = LisaMMU(setup=False, context=0)
        for seg in range(128):
            # map each segment to a unique physical base page = seg
            mmu.set_regs(context=0, segment=seg, sorg=seg & 0xFFF, slim=0x0700)
        for seg in range(128):
            logical = seg << 17
            phys = mmu.translate(logical)
            self.assertEqual(phys, (seg & 0xFFF) << 9,
                             f"segment {seg} mapping wrong")

    def test_unmapped_segments_fault(self):
        mmu = LisaMMU(setup=False, context=0)
        # map only segment 0
        mmu.set_regs(context=0, segment=0, sorg=0, slim=0x0700)
        # mark all others invalid
        for seg in range(1, 128):
            mmu.set_regs(context=0, segment=seg, sorg=0, slim=0x0C00)
        for seg in range(1, 128):
            with self.assertRaises(LisaBusError):
                mmu.translate(seg << 17)

    def test_segment_limit_boundary(self):
        mmu = LisaMMU(setup=False, context=0)
        # 1 page only
        mmu.set_regs(0, 5, sorg=0x010, slim=0x07FF)
        # page 0 ok
        self.assertEqual(mmu.translate((5 << 17) + 0x1FF), (0x010 << 9) + 0x1FF)
        # page 1 faults
        with self.assertRaises(LisaBusError):
            mmu.translate((5 << 17) + 0x200)


if __name__ == "__main__":
    unittest.main()
