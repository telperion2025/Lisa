"""M2 step 415: save and restore the machine state.

lisarun --save-state writes the whole machine (CPU, RAM, MMU, every device
and the disks) and --load-state starts from it. A run continued from a
saved state must go exactly as the unbroken run: the same registers and
the same screen at the end. Checked through ROM H's self-tests and start-up
menu (no disk images needed), on each Lisa 2 model, and from the debugger's
save and load commands. scripts/check-savestate.sh does the same with the
Office System on a ProFile, the Lisa 1 Twiggy and the Mac XL.
"""
import os
import re
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')


def run(args, **kw):
    """Runs lisarun without a floppy and with a clock that always starts the
    same. Any error fails the test."""
    r = subprocess.run([LISARUN, '--disk', '', '--fixed-clock'] + args, cwd=ROOT,
                       capture_output=True, text=True, timeout=300, **kw)
    if r.returncode != 0:
        raise AssertionError(r.stderr)
    return r


def end_state(stderr):
    """The registers line lisarun prints at the end, without the timing."""
    # Only the parts that must be the same in both runs.
    m = re.search(r'PC=\S+ SR=\S+ setup=\d ctx=\d', stderr)
    return m.group(0)


@unittest.skipUnless(os.path.exists(LISARUN), 'make build/lisarun first')
class TestSaveState(unittest.TestCase):
    def round_trip(self, model, split, total):
        # Run up to the split and save. Then run once without a break, and
        # once from the saved state, up to the same step.
        with tempfile.TemporaryDirectory() as d:
            st = os.path.join(d, 's.state')
            ref = os.path.join(d, 'ref.pbm')
            got = os.path.join(d, 'got.pbm')
            r = run(['--model', model, '--steps', str(split), '--save-state', st])
            self.assertIn('state saved to', r.stderr)
            r1 = run(['--model', model, '--steps', str(total), '--screen', ref])
            r2 = run(['--model', model, '--load-state', st,
                      '--steps', str(total - split), '--screen', got])
            self.assertIn('state loaded from', r2.stderr)
            self.assertEqual(end_state(r1.stderr), end_state(r2.stderr))
            # The screens are the same to the dot.
            self.assertEqual(open(ref, 'rb').read(), open(got, 'rb').read())

    def test_lisa_2_5(self):
        # split inside the memory test, end at the start-up menu
        self.round_trip('2/5', 1500000, 9000000)

    def test_lisa_2_10(self):
        self.round_trip('2/10', 3000000, 9000000)

    def test_mac_xl(self):
        self.round_trip('macxl', 2000000, 8000000)

    def test_not_a_state_file(self):
        with tempfile.TemporaryDirectory() as d:
            bad = os.path.join(d, 'bad.state')
            open(bad, 'wb').write(b'not a state')
            r = subprocess.run([LISARUN, '--disk', '', '--load-state', bad, '--steps', '10'],
                               cwd=ROOT, capture_output=True, text=True, timeout=60)
            self.assertEqual(r.returncode, 2)
            self.assertIn('not a lisarun state file', r.stderr)

    def test_other_model_refused(self):
        # a state with a hard disk does not load into a machine without one
        with tempfile.TemporaryDirectory() as d:
            st = os.path.join(d, 's.state')
            hd = os.path.join(d, 'hd.img')
            # Save with a hard disk, and load without.
            run(['--model', '2/5', '--hd', hd, '--steps', '1000', '--save-state', st])
            r = subprocess.run([LISARUN, '--disk', '', '--model', '2/5', '--load-state', st,
                                '--steps', '10'], cwd=ROOT, capture_output=True, text=True, timeout=60)
            self.assertEqual(r.returncode, 2)
            self.assertIn('with a hard disk', r.stderr)

    def test_debugger_save_and_load(self):
        with tempfile.TemporaryDirectory() as d:
            st = os.path.join(d, 's.state')
            # x shows the registers. Run on after saving, and then go back.
            cmds = 'r 300000\nsave %s\nx\nr 500000\nload %s\nx\nq\n' % (st, st)
            r = subprocess.run([LISARUN, '--debug', '--model', '2/5', '--disk', ''], cwd=ROOT,
                               input=cmds, capture_output=True, text=True, timeout=120)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('state saved to', r.stdout)
            self.assertIn('state loaded from', r.stdout)
            # x after the save, then after load: back where the save was made
            blocks = re.findall(r'PC=[0-9A-F]{6}.*?cycles=\d+', r.stdout, re.S)
            # power-on, after r, x after the save, after r, load, x
            self.assertEqual(len(blocks), 6, r.stdout)
            self.assertEqual(blocks[2], blocks[5])
            self.assertEqual(blocks[2], blocks[4])
            self.assertNotEqual(blocks[2], blocks[3])


if __name__ == '__main__':
    unittest.main()
