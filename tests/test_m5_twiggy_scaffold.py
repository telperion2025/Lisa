import os, tempfile, unittest

from lisa_emu.io.twiggy import TwiggyController


class TwiggyScaffoldTests(unittest.TestCase):
    def test_dual_drive_insert_eject(self):
        c = TwiggyController()
        with tempfile.NamedTemporaryFile(delete=False) as f:
            f.write(b'abc')
            path = f.name
        try:
            # Only the drive that got the disk has one.
            c.drive(0).insert(path)
            self.assertTrue(c.drive(0).present)
            self.assertFalse(c.drive(1).present)
            c.drive(0).eject()
            self.assertFalse(c.drive(0).present)
        finally:
            os.unlink(path)


if __name__ == '__main__':
    unittest.main()
