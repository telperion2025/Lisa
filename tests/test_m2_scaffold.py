import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.machine import Machine, interleave_rom_pairs, DEFAULT_BOOT_ROM_BASE
from lisa_emu.core.scheduler import Scheduler


class TestScheduler(unittest.TestCase):
    def test_schedule_and_advance(self):
        s = Scheduler(hz=100)
        seen = []
        # The later event is entered first.
        s.schedule(10, "a", lambda when: seen.append(("a", when)))
        s.schedule(5, "b", lambda when: seen.append(("b", when)))
        self.assertEqual(s.next_due(), 5)
        s.advance(4)
        # One step too early, so nothing may happen.
        self.assertEqual(seen, [])
        s.advance(1)
        # Each event comes at its time, the earlier one first.
        self.assertEqual(seen, [("b", 5)])
        s.advance(5)
        self.assertEqual(seen, [("b", 5), ("a", 10)])


class TestROM(unittest.TestCase):
    def test_interleave(self):
        lo = bytes([0x34, 0x78])
        hi = bytes([0x12, 0x56])
        # The high chip has the even addresses.
        self.assertEqual(interleave_rom_pairs(lo, hi), bytes([0x12, 0x34, 0x56, 0x78]))

    def test_load_rom_and_vectors(self):
        m = Machine("lisa2")
        # fake vector table at 0: SSP=0x00001000 PC=0x00002000
        m.bus[0:4] = (0x1000).to_bytes(4, 'big')
        m.bus[4:8] = (0x2000).to_bytes(4, 'big')
        self.assertEqual(m.reset_vectors(), (0x1000, 0x2000))

    def test_load_boot_rom_pair_file(self):
        root = Path(__file__).resolve().parents[1]
        lo = root / 'images/roms/lisa/lisa2_boot_lo_H.bin'
        hi = root / 'images/roms/lisa/lisa2_boot_hi_H.bin'
        if not lo.exists():
            self.skipTest('ROM not present')
        m = Machine("lisa2")
        image = m.load_boot_rom_pair(lo, hi, base=DEFAULT_BOOT_ROM_BASE)
        self.assertEqual(len(image), 16384)
        # The ROM is where the processor will look for it.
        self.assertEqual(m.bus[DEFAULT_BOOT_ROM_BASE:DEFAULT_BOOT_ROM_BASE+2], image[:2])

    def test_trace_run_disassembles(self):
        from lisa_emu import Asm68k
        m = Machine("lisa2")
        code,_,_ = Asm68k().assemble(["MOVEQ #1,D0","NOP","STOP #$2700"],0x1000)
        m.bus[0x1000:0x1000+len(code)] = code
        rows = m.trace_run(0x1000, 3)
        # Each row has the text of its instruction.
        self.assertIn('MOVEQ', rows[0]['text'])
        self.assertIn('D0', rows[0]['text'])
        self.assertIn('NOP', rows[1]['text'])


if __name__ == '__main__':
    unittest.main()
