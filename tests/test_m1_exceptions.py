"""M1 exception/privilege basic tests."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k


def make_mem(code, start=0x1000, mem_size=0x20000):
    """Memory with the assembled code in it, and the bytes of the code."""
    asm = Asm68k()
    obj, _, _ = asm.assemble(code, start)
    mem = bytearray(mem_size)
    mem[start:start+len(obj)] = obj
    return mem, obj


class TestExceptions(unittest.TestCase):
    def test_illegal_vectors(self):
        # vector 4 (illegal) -> handler at 0x2000
        mem = bytearray(0x10000)
        # set vector 4
        mem[4*4:4*4+4] = (0x2000).to_bytes(4, 'big')
        # illegal instruction at 0x1000
        # $4AFC is the opcode reserved for ILLEGAL.
        mem[0x1000:0x1002] = (0x4AFC).to_bytes(2, 'big')
        # handler: MOVEQ #1,D0; STOP
        code, _, _ = Asm68k().assemble(["MOVEQ #1, D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000+len(code)] = code
        emu = Emu68k(mem)
        d0 = emu.run(0x1000)
        self.assertEqual(d0, 1)

    def test_trap_vector(self):
        # TRAP #n uses vector 32 + n.
        # TRAP #3 -> vector 35
        mem = bytearray(0x10000)
        mem[35*4:35*4+4] = (0x2000).to_bytes(4, 'big')
        code, _, _ = Asm68k().assemble(["TRAP #3", "MOVEQ #0, D0", "STOP #$2700"], 0x1000)
        mem[0x1000:0x1000+len(code)] = code
        # The handler puts a number into D0 that the program itself never
        # would.
        handler, _, _ = Asm68k().assemble(["MOVEQ #99, D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000+len(handler)] = handler
        emu = Emu68k(mem)
        d0 = emu.run(0x1000)
        self.assertEqual(d0, 99)

    def test_trapv_taken(self):
        mem = bytearray(0x10000)
        # TRAPV uses vector 7.
        mem[7*4:7*4+4] = (0x2000).to_bytes(4, 'big')
        # cause overflow: 0x7FFFFFFF + 1 => V set, then TRAPV
        code, _, _ = Asm68k().assemble([
            "MOVE.L #$7FFFFFFF, D0",
            "ADD.L #1, D0",
            "TRAPV",
            "MOVEQ #0, D0",
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000+len(code)] = code
        handler, _, _ = Asm68k().assemble(["MOVEQ #1, D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000+len(handler)] = handler
        emu = Emu68k(mem)
        d0 = emu.run(0x1000)
        self.assertEqual(d0, 1)

    def test_divide_by_zero_vectors(self):
        mem = bytearray(0x10000)
        # A division by zero uses vector 5.
        mem[5*4:5*4+4] = (0x2000).to_bytes(4, 'big')
        code, _, _ = Asm68k().assemble([
            "MOVE.L #42, D0",
            # The divisor is 0.
            "MOVEQ #0, D1",
            "DIVU D1, D0",
            "MOVEQ #0, D0",
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000+len(code)] = code
        handler, _, _ = Asm68k().assemble(["MOVEQ #5, D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000+len(handler)] = handler
        emu = Emu68k(mem)
        d0 = emu.run(0x1000)
        self.assertEqual(d0, 5)

    def test_chk_vectors(self):
        mem = bytearray(0x10000)
        # CHK uses vector 6.
        mem[6*4:6*4+4] = (0x2000).to_bytes(4, 'big')
        code, _, _ = Asm68k().assemble([
            "MOVEQ #10, D0",
            "MOVEQ #5, D1",
            "CHK D1, D0",   # 10 > 5 => CHK fails
            "MOVEQ #0, D0",
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000+len(code)] = code
        handler, _, _ = Asm68k().assemble(["MOVEQ #6, D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000+len(handler)] = handler
        emu = Emu68k(mem)
        d0 = emu.run(0x1000)
        self.assertEqual(d0, 6)


if __name__ == "__main__":
    unittest.main()
