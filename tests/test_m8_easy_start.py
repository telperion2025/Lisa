"""Starting lisarun from anywhere: the ROMs are found beside the program
(build/lisarun finds images/roms/lisa in the folder above it), so it runs
with the current folder somewhere else entirely.
"""
import os
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')


class TestEasyStart(unittest.TestCase):
    def test_roms_found_from_another_folder(self):
        # Start in an empty folder.
        with tempfile.TemporaryDirectory() as d:
            r = subprocess.run([LISARUN, '--model', '2/5', '--disk', '', '--fixed-clock',
                                '--steps', '200000'],
                               capture_output=True, text=True, cwd=d)
            self.assertEqual(r.returncode, 0, r.stderr[-1000:])
            self.assertNotIn('no ROM file', r.stderr)
            self.assertIn('200000 steps', r.stderr)


if __name__ == '__main__':
    unittest.main()
