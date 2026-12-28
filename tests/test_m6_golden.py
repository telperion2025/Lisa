"""M6 steps 794 and 430: golden sessions and screenshot comparison.

scripts/golden-session.py runs each tests/golden/*.session (the machine,
disks, input and named screen checkpoints) and compares every checkpoint's
screen with the SHA-256 recorded for it; a screen that differs is reported
with the number of dots changed and a picture of them. The sessions that
need only the ROMs run here; scripts/check-golden.sh runs them all (the
Office System, MacWorks and Lisa 1 sessions need the disk images).
"""
import glob
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')
TOOL = os.path.join(ROOT, 'scripts', 'golden-session.py')


def golden(*args):
    """Runs the script and gives its result."""
    return subprocess.run([sys.executable, TOOL] + list(args), cwd=ROOT,
                          capture_output=True, text=True, timeout=600)


@unittest.skipUnless(os.path.exists(LISARUN), 'make build/lisarun first')
class TestGoldenSessions(unittest.TestCase):
    def test_rom_sessions_match(self):
        sessions = sorted(glob.glob(os.path.join(ROOT, 'tests', 'golden', 'rom-*.session')))
        self.assertGreaterEqual(len(sessions), 3)
        r = golden('check', *sessions)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        # Nine screens in all.
        self.assertEqual(r.stdout.count('ok    '), 9, r.stdout)

    def test_changed_screen_is_reported_with_a_diff(self):
        src = os.path.join(ROOT, 'tests', 'golden', 'rom-h-2-5.session')
        with tempfile.TemporaryDirectory() as d:
            # the recording of another checkpoint stands in for a screen
            # the emulator no longer draws the same
            sess = os.path.join(d, 'rom-h-2-5.session')
            text = open(src).read()
            want = [l for l in text.splitlines() if l.startswith('expect startup-menu ')][0]
            other = [l for l in text.splitlines() if l.startswith('expect selftest ')][0].split()[2]
            open(sess, 'w').write(text.replace(want, 'expect startup-menu ' + other))
            shutil.copyfile(os.path.join(ROOT, 'tests', 'golden', 'rom-h-2-5-selftest.pbm'),
                            os.path.join(d, 'rom-h-2-5-startup-menu.pbm'))
            r = golden('check', sess)
            # The script fails, names the screen, and says how much is
            # different.
            self.assertEqual(r.returncode, 1, r.stdout)
            self.assertIn('FAIL  rom-h-2-5: startup-menu differs', r.stdout)
            self.assertRegex(r.stdout, r'[1-9]\d* dots differ')
            self.assertIn('ok    rom-h-2-5: selftest', r.stdout)

    def test_missing_disk_skips(self):
        with tempfile.TemporaryDirectory() as d:
            sess = os.path.join(d, 'x.session')
            # A session whose disk is not there.
            open(sess, 'w').write('args --model 2/5\nhd no/such/disk.img\nsteps 10\n')
            r = golden('check', sess)
            # That is not an error.
            self.assertEqual(r.returncode, 0)
            self.assertIn('skip  x: needs no/such/disk.img', r.stdout)


if __name__ == '__main__':
    unittest.main()
