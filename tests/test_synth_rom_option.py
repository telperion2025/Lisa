"""lisarun --boot-rom S loads the replacement boot ROM (docs/synthetic-roms.md
section 7) from build/synth, or --synth-rom-dir: synth_boot_hi/lo.bin, and
synth_xl_boot_hi/lo.bin with the Mac XL's screen on --model macxl; and
--rom-set synthetic, which needs no Apple ROM file. The ROM
here is a stand-in made by the test: its reset vector points at a loop.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE)."""
import os
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
from lisa_emu import Asm68k  # noqa: E402

# LISARUN in the environment can name another program to test.
LISARUN = os.environ.get('LISARUN', os.path.join(ROOT, 'build', 'lisarun'))


def stand_in(entry: int = 0xFE0040) -> bytes:
    """16 KB with SSP $480 and PC `entry`, a loop there, and the checksum
    word at $3FFE set so the image sums to 0 as lisarun checks it."""
    code, _, _ = Asm68k().assemble(["LOOP:", "NOP", "BRA.B LOOP"], entry)
    img = bytearray(16384)
    img[0:8] = (0x480).to_bytes(4, 'big') + entry.to_bytes(4, 'big')
    off = entry - 0xFE0000
    # The loop at the entry.
    img[off:off + len(code)] = code
    # The byte that names the version of the ROM.
    img[0x3FFC:0x3FFE] = b'\x02\x80'
    # The same sum as lisarun computes. The last word makes it 0.
    d = 0
    for i in range(0, 0x3FFE, 2):
        d = (d + int.from_bytes(img[i:i + 2], 'big')) & 0xFFFF
        d = ((d << 1) | (d >> 15)) & 0xFFFF
    img[0x3FFE:0x4000] = ((-d) & 0xFFFF).to_bytes(2, 'big')
    return bytes(img)


def write_pair(d: str, prefix: str, img: bytes) -> None:
    with open(os.path.join(d, prefix + '_hi.bin'), 'wb') as f:
        # The high chip has the even addresses, and the low one the odd.
        f.write(img[0::2])
    with open(os.path.join(d, prefix + '_lo.bin'), 'wb') as f:
        f.write(img[1::2])


def run(*args):
    """Runs lisarun for 3000 instructions without a disk."""
    return subprocess.run([LISARUN, '--disk', '', '--steps', '3000', *args],
                          capture_output=True, text=True, cwd=ROOT)


@unittest.skipUnless(os.path.exists(LISARUN), 'needs build/lisarun')
class TestSynthRomOption(unittest.TestCase):
    def test_lisa_build_runs_from_its_reset_vector(self):
        with tempfile.TemporaryDirectory() as d:
            write_pair(d, 'synth_boot', stand_in(0xFE0040))
            r = run('--model', '2/5', '--boot-rom', 'S', '--synth-rom-dir', d)
            self.assertEqual(r.returncode, 0, r.stderr[-1000:])
            # Where the machine was at the end: still in the loop.
            pc = int(re.search(r'PC=([0-9A-F]+)', r.stderr + r.stdout).group(1), 16)
            self.assertIn(pc, range(0xFE0040, 0xFE0044))
            self.assertNotIn('checksum', r.stderr)

    def test_macxl_build_and_screen(self):
        with tempfile.TemporaryDirectory() as d:
            write_pair(d, 'synth_xl_boot', stand_in(0xFE0100))
            pbm = os.path.join(d, 's.pbm')
            r = run('--model', 'macxl', '--boot-rom', 'S', '--synth-rom-dir', d,
                    '--screen', pbm)
            self.assertEqual(r.returncode, 0, r.stderr[-1000:])
            pc = int(re.search(r'PC=([0-9A-F]+)', r.stderr + r.stdout).group(1), 16)
            self.assertIn(pc, range(0xFE0100, 0xFE0104))
            # The size of the picture is that of the Mac XL's screen.
            with open(pbm, 'rb') as f:
                self.assertEqual(f.read().split(b'\n')[1], b'608 431')

    def test_sxl_is_the_xl_build_on_any_model(self):
        with tempfile.TemporaryDirectory() as d:
            write_pair(d, 'synth_xl_boot', stand_in(0xFE0100))
            pbm = os.path.join(d, 's.pbm')
            r = run('--model', '2/5', '--boot-rom', 'SXL', '--synth-rom-dir', d,
                    '--screen', pbm)
            self.assertEqual(r.returncode, 0, r.stderr[-1000:])
            pc = int(re.search(r'PC=([0-9A-F]+)', r.stderr + r.stdout).group(1), 16)
            self.assertIn(pc, range(0xFE0100, 0xFE0104))
            with open(pbm, 'rb') as f:
                self.assertEqual(f.read().split(b'\n')[1], b'608 431')

    def test_missing_build_is_reported(self):
        with tempfile.TemporaryDirectory() as d:
            r = run('--boot-rom', 'S', '--synth-rom-dir', d)
            self.assertEqual(r.returncode, 2)
            self.assertIn('synth_boot_lo.bin', r.stderr)

    def test_bad_checksum_is_reported(self):
        with tempfile.TemporaryDirectory() as d:
            # One bit wrong in the checksum.
            img = bytearray(stand_in())
            img[0x3FFE] ^= 1
            write_pair(d, 'synth_boot', bytes(img))
            r = run('--boot-rom', 'S', '--synth-rom-dir', d)
            self.assertIn('boot ROM S fails its checksum', r.stderr)

    def test_rom_set_synthetic_needs_no_rom_dir(self):
        """--rom-set synthetic: boot ROM S with no file from --rom-dir."""
        with tempfile.TemporaryDirectory() as d, tempfile.TemporaryDirectory() as empty:
            write_pair(d, 'synth_boot', stand_in(0xFE0040))
            r = run('--model', '2/5', '--rom-set', 'synthetic', '--synth-rom-dir', d,
                    '--rom-dir', empty)
            self.assertEqual(r.returncode, 0, r.stderr[-1000:])
            pc = int(re.search(r'PC=([0-9A-F]+)', r.stderr + r.stdout).group(1), 16)
            self.assertIn(pc, range(0xFE0040, 0xFE0044))
            self.assertNotIn('I/O ROM', r.stderr)


if __name__ == '__main__':
    unittest.main()
