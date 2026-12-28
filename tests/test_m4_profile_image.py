import os, tempfile, unittest

from lisa_emu.io.profile import BlockDeviceImage, ProFileDrive, SECTOR_SIZE, load_raw_block_image


class ProfileImageTests(unittest.TestCase):
    def test_read_write_block(self):
        img = BlockDeviceImage(name='t', data=bytearray(SECTOR_SIZE * 4))
        img.write_block(2, b'\xAA' * SECTOR_SIZE)
        # The block that was written, and one that was not.
        self.assertEqual(img.read_block(2), b'\xAA' * SECTOR_SIZE)
        self.assertEqual(img.read_block(0), b'\x00' * SECTOR_SIZE)

    def test_load_raw_image(self):
        with tempfile.NamedTemporaryFile(delete=False) as f:
            f.write(b'\x01' * (SECTOR_SIZE * 2))
            path = f.name
        try:
            img = load_raw_block_image(path)
            # The number of blocks follows from the size of the file.
            self.assertEqual(img.block_count, 2)
            self.assertEqual(img.read_block(1)[0], 0x01)
        finally:
            os.unlink(path)

    def test_drive_scaffold(self):
        d = ProFileDrive()
        # An empty drive must say so.
        with self.assertRaises(RuntimeError):
            d.read_block(0)
        d.insert(BlockDeviceImage(name='t', data=bytearray(SECTOR_SIZE)))
        self.assertEqual(len(d.read_block(0)), SECTOR_SIZE)


if __name__ == '__main__':
    unittest.main()
