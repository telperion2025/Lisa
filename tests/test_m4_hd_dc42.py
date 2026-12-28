"""M4 step 587: DC42 hard disk images (LisaEm's form).

scripts/hd-image.py converts between lisarun's raw hard disk image and
DC42 in the layout LisaEm's src/storage/profile.c uses (data, then 20-byte
tags, block B at sector deinterleave5(B)); pascal/src/profile.pas reads and
writes the same (make hdtest, DC42 hard disk images). Here: the converter
round trip and lisarun refusing a DC42 image of the wrong size.
"""
import os
import random
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')
sys.path.insert(0, os.path.join(ROOT, 'scripts'))
# The name of the script has a dash in it, so a plain import does not work.
import importlib.util
_spec = importlib.util.spec_from_file_location('hd_image', os.path.join(ROOT, 'scripts', 'hd-image.py'))
hd_image = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(hd_image)


class TestHdImage(unittest.TestCase):
    def test_round_trip(self):
        # Random contents, so that every mistake in the order shows.
        rnd = random.Random(587)
        raw = bytes(rnd.getrandbits(8) for _ in range(9728 * 532))
        img = hd_image.to_dc42(raw)
        self.assertEqual(len(img), 84 + 9728 * 532)
        # The mark at the end of a DC42 header.
        self.assertEqual(img[82:84], b'\x01\x00')
        # block 1 lies at sector 13: its data and its tag
        self.assertEqual(img[84 + 13 * 512:84 + 14 * 512], raw[532 + 20:2 * 532])
        tags = 84 + 9728 * 512
        self.assertEqual(img[tags + 13 * 20:tags + 14 * 20], raw[532:532 + 20])
        self.assertEqual(hd_image.to_raw(img), raw)

    def test_deinterleave_is_a_permutation(self):
        # Every number once: no sector is used twice or left out.
        self.assertEqual(sorted(hd_image.deinterleave5(b) for b in range(64)), list(range(64)))


@unittest.skipUnless(os.path.exists(LISARUN), 'make build/lisarun first')
class TestLisarunDC42(unittest.TestCase):
    def test_wrong_size_refused(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'small.dc42')
            # An image with too few blocks.
            open(p, 'wb').write(hd_image.to_dc42(bytes(128 * 532)))
            r = subprocess.run([LISARUN, '--model', '2/5', '--disk', '', '--hd', p, '--steps', '10'],
                               cwd=ROOT, capture_output=True, text=True, timeout=60)
            self.assertEqual(r.returncode, 2)
            self.assertIn('128 blocks; this drive has 9728', r.stderr)

    def test_boots_rom_with_a_blank_dc42(self):
        with tempfile.TemporaryDirectory() as d:
            # The file is not there yet, and lisarun makes it.
            p = os.path.join(d, 'blank.dc42')
            r = subprocess.run([LISARUN, '--model', '2/5', '--disk', '', '--hd', p, '--steps', '20000000'],
                               cwd=ROOT, capture_output=True, text=True, timeout=120)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('blocks read', r.stderr)


if __name__ == '__main__':
    unittest.main()
