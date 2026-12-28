"""More M1 MMU tests: supervisor context, per-segment CPU sweep."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k, LisaMMU

class TestMMUSupervisorContext(unittest.TestCase):
    def test_user_uses_selected_context_supervisor_uses_context_0(self):
        mmu = LisaMMU(setup=False, context=3)
        # context 3 maps seg0 to 0x400, context 0 maps seg0 to 0x800
        mmu.set_regs(context=3, segment=0, sorg=0x002, slim=0x0700)
        mmu.set_regs(context=0, segment=0, sorg=0x004, slim=0x0700)
        # user accesses use the selected context (3)
        self.assertEqual(mmu.translate(0x000100, supervisor=False), 0x000400 + 0x100)
        # supervisor accesses always use context 0 (patent 4,926,316)
        self.assertEqual(mmu.translate(0x000100, supervisor=True), 0x000800 + 0x100)
        # switching context changes the user mapping
        mmu.context = 0
        self.assertEqual(mmu.translate(0x000100), 0x000800 + 0x100)

class TestMMUSegmentSweepCPU(unittest.TestCase):
    def test_cpu_can_execute_in_high_mapped_segment(self):
        # map logical segment 2 (0x040000) to physical 0x000000 for code,
        # and also provide data mapping.
        mmu = LisaMMU(setup=False, context=0)
        # segment 2 -> physical base 0 (sorg 0)
        mmu.set_regs(context=0, segment=2, sorg=0x000, slim=0x0700)
        mem = bytearray(0x20000)
        code, _, _ = Asm68k().assemble(["MOVEQ #42, D0", "STOP #$2700"], 0x040100)
        # physical = SORG*512 + offset_in_seg = 0 + 0x0100
        phys = 0x000100
        mem[phys:phys+len(code)] = code
        emu = Emu68k(mem, lisa_mmu=mmu)
        self.assertEqual(emu.run(0x040100), 42)

    def test_sweep_all_segments_translate_distinct(self):
        mmu = LisaMMU(setup=False)
        # A different origin for each segment.
        for seg in range(128):
            mmu.set_regs(0, seg, sorg=seg, slim=0x0700)
        seen = set()
        for seg in range(128):
            p = mmu.translate(seg << 17)
            seen.add(p)
        # No two may land at the same place.
        self.assertEqual(len(seen), 128)

if __name__ == "__main__":
    unittest.main()
