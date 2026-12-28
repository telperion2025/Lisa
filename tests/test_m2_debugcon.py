"""M2 step 414: lisarun --debug, the step/run/stop controls.

Drives build/lisarun --debug through ROM H's first instructions: single
steps from the reset vector, a breakpoint in the memory-sizing loop that
stops a run, deleting it, memory display, and the screen saved from the
prompt.
"""
import os
import re
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')


@unittest.skipUnless(os.path.exists(LISARUN), 'make build/lisarun first')
class TestDebugConsole(unittest.TestCase):
    def debug(self, commands):
        """Gives the debugger its commands as if they were typed, and returns
        what it shows."""
        r = subprocess.run([LISARUN, '--debug', '--model', '2/5'], cwd=ROOT,
                           input=commands, capture_output=True, text=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def test_step_from_reset(self):
        out = self.debug('s\ns 2\nq\n')
        # The registers are shown after each step.
        pcs = re.findall(r'PC=([0-9A-F]{6})', out)
        # Reset vector PC $FE00F6 (ROM H), then one step, then two more.
        self.assertEqual(pcs[0], 'FE00F6')
        self.assertIn('1 instructions', out)
        self.assertIn('2 instructions', out)
        self.assertEqual(pcs[-1], 'FE0104')
        self.assertIn('A7=00000480', out)     # the reset SSP

    def test_breakpoint_stops_run_and_delete(self):
        # Set a breakpoint, list it, run, delete it, list again and run on.
        out = self.debug('b fe0ef8\nb\nr 5000000\nd fe0ef8\nb\nr 1000\nq\n')
        self.assertIn('breakpoint at FE0EF8', out)
        m = re.search(r'(\d+) instructions; breakpoint at FE0EF8', out)
        self.assertIsNotNone(m, out)
        # It stopped at the breakpoint, and not because the steps ran out.
        self.assertLess(int(m.group(1)), 5000000)
        self.assertIn('breakpoint at FE0EF8 deleted', out)
        self.assertIn('no breakpoints', out)
        # Without the breakpoint it runs all the steps.
        self.assertIn('1000 instructions\n', out)

    def test_memory_and_screen(self):
        with tempfile.TemporaryDirectory() as d:
            pbm = os.path.join(d, 's.pbm')
            out = self.debug('m fe0000 10\nr 200000\nscreen %s\nq\n' % pbm)
            # The ROM's reset vectors as the CPU sees them at $FE0000.
            self.assertIn('FE0000: 00 00 04 80 00 FE 00 F6', out)
            # P4 marks a black and white picture.
            self.assertTrue(open(pbm, 'rb').read().startswith(b'P4'))
            self.assertIn('screen saved to', out)


if __name__ == '__main__':
    unittest.main()
