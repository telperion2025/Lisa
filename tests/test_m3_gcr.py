"""GCR codec reference (lisa_emu/io/gcr.py): the code table against the
disk controller ROMs, the fixture vectors pascal/tests/gcrtest.pas checks
the Pascal codec against, and round trips."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from lisa_emu.io import gcr  # noqa: E402


def fixture_buffers():
    """The four sectors of the fixture file: zeros, ones, a ramp, and numbers
    from a simple generator that the Pascal test has as well."""
    x = 1984
    lcg = bytearray()
    for _ in range(524):
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        lcg.append((x >> 16) & 0xFF)
    return {'zero': bytes(524), 'ones': b'\xff' * 524,
            'ramp': bytes(i & 0xFF for i in range(524)), 'lcg': bytes(lcg)}


class GCRTests(unittest.TestCase):
    # The controllers have the same table at the start of their ROMs.
    def test_table_is_the_disk_roms(self):
        for rom in ('lisa2_5_disk_rom_290B.bin', 'lisa2_10_disk_rom_281D.bin',
                    'lisa1_io_rom_twiggy_0138E.bin'):
            data = (ROOT / 'images/roms/lisa' / rom).read_bytes()
            self.assertEqual(bytes(gcr.NIBL), data[:64], rom)

    def test_fixture_vectors(self):
        lines = [l for l in (ROOT / 'tests/fixtures/gcr_vectors.txt').read_text().splitlines()
                 if l and not l.startswith('#')]
        bufs = fixture_buffers()
        self.assertEqual(len(lines), 8)
        # Two lines for each: the name with the sector, and the codes.
        for head, codes in zip(lines[::2], lines[1::2]):
            name, sector = head.split()
            enc = gcr.encode_data(int(sector), bufs[name])
            self.assertEqual(enc.hex(), codes, name)
            # And back again.
            self.assertEqual(gcr.decode_data(enc), (int(sector), bufs[name]))

    def test_address_round_trip(self):
        # Every place on a disk with two sides.
        for track in range(80):
            for side in (0, 1):
                for sector in range(12):
                    f = gcr.encode_address(track, sector, side, 0x22)
                    self.assertEqual(gcr.decode_address(f), (track, sector, side, 0x22))

    def test_corruption_caught(self):
        buf = bytes((i * 37 + 11) & 0xFF for i in range(524))
        enc = bytearray(gcr.encode_data(9, buf))
        # Change one code after the other. The checksum must notice each.
        for p in range(4, 4 + 699 + 4):
            old = enc[p]
            enc[p] = gcr.NIBL[gcr.DENIBL[old] ^ 0x20]
            with self.assertRaises(gcr.GCRError):
                gcr.decode_data(bytes(enc))
            # Put the right one back.
            enc[p] = old


if __name__ == '__main__':
    unittest.main()
