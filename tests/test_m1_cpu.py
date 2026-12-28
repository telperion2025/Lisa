"""M1 CPU/MMU groundwork tests (known-answer)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k


class Test24BitAddressing(unittest.TestCase):
    def test_read_write_above_64k(self):
        mem = bytearray(0x20000)  # 128 KB
        # Data above 64 KB, which an address of 16 bits could not reach.
        mem[0x10010] = 0xAB
        mem[0x10011] = 0xCD
        emu = Emu68k(mem)
        # MOVE.L $10010, D0 ; STOP
        code, _, _ = Asm68k().assemble([
            "MOVE.L $10010, D0",
            "STOP #$2700",              # ends the run
        ], 0x2000)
        mem[0x2000:0x2000+len(code)] = code
        self.assertEqual(emu.run(0x2000), 0xABCD0000 & 0xFFFFFFFF)

    def test_execute_from_above_64k(self):
        mem = bytearray(0x30000)
        code, _, _ = Asm68k().assemble([
            "MOVE.L #$11223344, D0",
            "STOP #$2700",
        ], 0x20000)
        mem[0x20000:0x20000+len(code)] = code
        emu = Emu68k(mem)
        # The program itself lies above 64 KB.
        self.assertEqual(emu.run(0x20000), 0x11223344)


if __name__ == "__main__":
    unittest.main()
