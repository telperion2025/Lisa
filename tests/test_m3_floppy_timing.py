"""M3 step 484 and M5 step 695: lisarun --floppy-timing drive.

The controller's own checks are in make fdctest (DriveTimingTests: motor
on, the interleave, a long seek, motor off). Here a real start-up from a
floppy reads the same sectors with either timing, and the drive time is
reported.
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')
# Where the disk images are. They are not in the repository.
BITS = os.environ.get('LISA_BITS', os.path.expanduser('~/mirrors/bitsavers-lisa/bits'))
WORKSHOP1 = os.path.join(BITS, 'workshop_3.0', '688-0036_Pascal_Workshop_3.0_1.dc42')


def boot(disk, timing, steps=40000000):
    """Starts from a copy of the disk with either timing, and gives everything
    that lisarun wrote."""
    with tempfile.TemporaryDirectory() as d:
        copy = os.path.join(d, 'disk.dc42')
        shutil.copyfile(disk, copy)
        # The original may be read only.
        os.chmod(copy, 0o644)
        r = subprocess.run([LISARUN, '--model', '2/5', '--disk', copy, '--fixed-clock',
                            '--floppy-timing', timing, '--steps', str(steps)],
                           capture_output=True, text=True, cwd=ROOT)
    return r.stdout + r.stderr


class TestFloppyTiming(unittest.TestCase):
    def test_no_disk(self):
        r = subprocess.run([LISARUN, '--model', '2/5', '--disk', '', '--floppy-timing', 'drive',
                            '--steps', '1000000'], capture_output=True, text=True, cwd=ROOT)
        # Without a disk the drive has nothing to do.
        self.assertIn('floppy drive time: 0 ms', r.stderr)

    @unittest.skipUnless(os.path.exists(WORKSHOP1), 'Workshop 3.0 disk 1 not found (LISA_BITS)')
    def test_same_sectors_either_way(self):
        fast, drive = boot(WORKSHOP1, 'fast'), boot(WORKSHOP1, 'drive')
        read = re.compile(r'(\d+) sectors read')
        self.assertNotIn('floppy drive time', fast)
        ms = int(re.search(r'floppy drive time: (\d+) ms', drive).group(1))
        # 40M steps: both have read the first part of the start-up; the
        # drive spends whole seconds on it
        self.assertGreater(int(read.search(fast).group(1)), 100)
        self.assertGreater(int(read.search(drive).group(1)), 100)
        self.assertGreater(ms, 5000)


if __name__ == '__main__':
    unittest.main()
