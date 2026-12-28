"""M4 step 596: lisarun --reloc-check watches the MMU maps.

The full check is scripts/check-relocation.sh (the everyday Office
session, minutes long). Here: the report is printed, and an Office start
up from the hard disk (when build/apps-hd.img is there) keeps every
process map inside the RAM with no writes to empty sockets.
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')
APPS_HD = os.path.join(ROOT, 'build', 'apps-hd.img')


def run(*args):
    """Runs lisarun with the check, and gives everything it wrote."""
    r = subprocess.run([LISARUN, '--fixed-clock', '--reloc-check'] + list(args),
                       capture_output=True, text=True, cwd=ROOT)
    return r.stdout + r.stderr


class TestRelocCheck(unittest.TestCase):
    def test_report_without_an_os(self):
        out = run('--model', '2/5', '--disk', '', '--steps', '2000000')
        # the boot ROM itself moves its map up to where the RAM starts ($80000)
        self.assertRegex(out, r'relocation check: \d+ segments mapped to a new place \(\d+ KB\), 0 of them not')
        self.assertIn('map check: 0 process maps checked', out)

    # The hard disk with the Office System takes long to make, so it is only
    # used when it is there.
    @unittest.skipUnless(os.path.exists(APPS_HD), 'scripts/install-office-apps.sh first')
    def test_office_start_up(self):
        with tempfile.TemporaryDirectory() as d:
            hd = os.path.join(d, 'hd.img')
            shutil.copyfile(APPS_HD, hd)
            out = run('--model', '2/5', '--disk', '', '--no-forcing', '--hd', hd,
                      '--steps', '60000000')
        m = re.search(r'map check: (\d+) process maps checked as the OS left setup mode; '
                      r'(\d+) segments past the end of RAM, (\d+) pairs of overlapping '
                      r'writable segments, (\d+) writes to empty RAM sockets', out)
        self.assertTrue(m, out[-2000:])
        # Many maps were checked, and none had anything wrong.
        self.assertGreater(int(m.group(1)), 1000)
        self.assertEqual((m.group(2), m.group(3), m.group(4)), ('0', '0', '0'))
        self.assertGreater(int(re.search(r'relocation check: (\d+) segments', out).group(1)), 0)


if __name__ == '__main__':
    unittest.main()
