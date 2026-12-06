import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu.core.video import Video
from lisa_emu.machine import Machine

class TestVideo(unittest.TestCase):
    def test_framebuffer_size(self):
        v = Video()
        self.assertEqual(len(v.framebuffer), 90*364)

    def test_pixel_roundtrip(self):
        v = Video()
        v.set_pixel(0,0,True)
        v.set_pixel(7,0,True)
        v.set_pixel(8,0,True)
        self.assertEqual(v.get_pixel(0,0), 1)
        self.assertEqual(v.get_pixel(1,0), 0)
        self.assertEqual(v.get_pixel(7,0), 1)
        self.assertEqual(v.get_pixel(8,0), 1)

    def test_machine_has_video(self):
        m = Machine('lisa2')
        self.assertEqual(m.video.width, 720)

if __name__ == '__main__':
    unittest.main()
