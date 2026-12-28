"""More M1 MMU tests: multi-segment CPU mapping, invalid sweep via CPU."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k, LisaMMU

class TestMultiSegmentCPU(unittest.TestCase):
    def test_code_and_data_in_different_segments(self):
        mmu = LisaMMU(setup=False, context=0)
        # seg0: code at physical 0x0000 (identity)
        mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)
        # seg1: data mapped to physical 0x10000 (sorg=0x80 => 0x80*512=0x10000)
        mmu.set_regs(0, 1, sorg=0x080, slim=0x0700)
        mem = bytearray(0x20000)
        mem[0x10010:0x10014] = (0x55667788).to_bytes(4,'big')
        # logical 0x020010 (seg1, offset 0x10) should read physical 0x10010
        code,_,_=Asm68k().assemble(["MOVE.L $020010,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem, lisa_mmu=mmu).run(0x1000), 0x55667788)

    def test_invalid_segment_bus_error_vector(self):
        mmu = LisaMMU(setup=False, context=0)
        mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)
        # seg5 invalid
        mmu.set_regs(0, 5, sorg=0x000, slim=0x0C00)
        mem = bytearray(0x20000)
        # Vector 2 is the bus error.
        mem[2*4:2*4+4]=(0x2000).to_bytes(4,'big')
        # $0A0000 is the start of segment 5.
        code,_,_=Asm68k().assemble(["MOVE.L $0A0000,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        handler,_,_=Asm68k().assemble(["MOVEQ #9,D0","STOP #$2700"],0x2000)
        mem[0x2000:0x2000+len(handler)]=handler
        self.assertEqual(Emu68k(mem, lisa_mmu=mmu).run(0x1000), 9)

    def test_all_segments_mmu_register_roundtrip(self):
        mmu = LisaMMU(setup=True, context=2)
        for seg in range(128):
            # write SLIM and SORG via register interface
            # The registers of a segment lie in the segment itself, at $8000
            # and $8008.
            base = (seg << 17) + 0x8000
            mmu.write_reg(base, 0x0700 | (seg & 0xFF))  # SLIM
            mmu.write_reg(base + 8, seg & 0xFFF)         # SORG
        for seg in range(128):
            sorg, slim = mmu.get_regs(2, seg)
            self.assertEqual(sorg, seg & 0xFFF)
            self.assertEqual(slim & 0x0F00, 0x0700)

if __name__ == "__main__":
    unittest.main()
