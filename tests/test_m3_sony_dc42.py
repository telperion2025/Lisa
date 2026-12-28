import io
import os
import zipfile
import unittest

from lisa_emu.io.sony_disk import (
    BLOCKS_PER_SIDE,
    BYTES_PER_SECTOR,
    SonyDisk,
    address_to_block,
    block_to_address,
    parse_dc42,
    sectors_per_track,
)


TOSEC = 'images/disks/Apple_Lisa_TOSEC_2012_04_23.zip'
NEEDS_TOSEC = unittest.skipUnless(
    os.path.exists(TOSEC), TOSEC + ' not fetched (scripts/fetch-resources.sh --os)')


class SonyDC42Tests(unittest.TestCase):
    def test_geometry_from_sonyasm_table(self):
        self.assertEqual(BLOCKS_PER_SIDE, 800)
        # The first and the last track of each zone. Outer tracks are longer
        # and hold more sectors.
        self.assertEqual([sectors_per_track(t) for t in (0, 15, 16, 31, 32, 47, 48, 63, 64, 79)],
                         [12, 12, 11, 11, 10, 10, 9, 9, 8, 8])

    def test_block_address_round_trip(self):
        # Blocks at the ends of tracks and zones, on both sides.
        for b in [0, 1, 11, 12, 191, 192, 368, 528, 672, 799, 800, 991, 1599]:
            if b >= 800:
                # top side
                pass
            a = block_to_address(b, sides=2)
            b2 = address_to_block(a.side, a.track, a.sector, sides=2)
            self.assertEqual(b2, b)
            self.assertTrue(0 <= a.sector < sectors_per_track(a.track))

    @NEEDS_TOSEC
    def test_dc42_parse_tosec_office_system_disk1(self):
        # The collection is a ZIP file with ZIP files in it.
        z = zipfile.ZipFile(TOSEC)
        name = [n for n in z.namelist() if 'Lisa Office System (1984)(Apple)(Disk 1 of 5).zip' in n][0]
        z2 = zipfile.ZipFile(io.BytesIO(z.read(name)))
        img_name = [n for n in z2.namelist() if n.endswith('.image')][0]
        img = parse_dc42(z2.read(img_name))
        # One side: 800 sectors of 512 bytes with tags of 12.
        self.assertEqual(img.data_size, 409600)
        self.assertEqual(img.tag_size, 9600)
        self.assertEqual(img.block_count, 800)
        self.assertEqual(img.sides, 1)
        b0 = img.read_block(0)
        self.assertEqual(len(b0), BYTES_PER_SECTOR)
        # Lisa boot block contains boot signature $AAAA (observed in image).
        self.assertIn(b'\xAA\xAA', b0[:64])
        disk = SonyDisk(img)
        # The first sector is block 0.
        self.assertEqual(disk.read_sector(0, 0, 0), b0)
        self.assertTrue(img.checksums_ok)

    @NEEDS_TOSEC
    def test_dc42_checksums_catch_changes(self):
        z = zipfile.ZipFile(TOSEC)
        name = [n for n in z.namelist() if 'LisaCalc (1984)' in n][0]
        z2 = zipfile.ZipFile(io.BytesIO(z.read(name)))
        raw = bytearray(z2.read([n for n in z2.namelist() if n.endswith('.image')][0]))
        self.assertTrue(parse_dc42(bytes(raw)).checksums_ok)
        raw[84 + 409600 + 5] ^= 0xFF          # block 0's tag: not summed
        self.assertTrue(parse_dc42(bytes(raw)).checksums_ok)
        raw[84 + 7] ^= 1                       # a data bit
        self.assertFalse(parse_dc42(bytes(raw)).checksums_ok)


if __name__ == '__main__':
    unittest.main()
