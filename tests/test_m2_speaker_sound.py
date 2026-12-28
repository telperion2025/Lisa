"""The speaker (speaker.pas): lisarun --sound FILE.wav records what the
Lisa plays. The boot ROM beeps during its self-test, so a run to the
startup menu writes a WAV with sound in it.
"""
import os
import re
import struct
import subprocess
import tempfile
import unittest
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')


class TestSound(unittest.TestCase):
    def test_rom_beep_recorded(self):
        with tempfile.TemporaryDirectory() as d:
            wav = os.path.join(d, 'boot.wav')
            r = subprocess.run([LISARUN, '--model', '2/5', '--disk', '', '--fixed-clock',
                                '--steps', '12000000', '--sound', wav],
                               capture_output=True, text=True, cwd=ROOT)
            # lisarun says at the end what it recorded.
            m = re.search(r'sound: ([\d.]+) s sounding, (\d+) samples, peak (\d+)', r.stderr)
            self.assertTrue(m, r.stderr[-1000:])
            self.assertGreater(float(m.group(1)), 0.1)
            w = wave.open(wav)
            # One channel of 16 bit samples.
            self.assertEqual((w.getnchannels(), w.getsampwidth()), (1, 2))
            # The file must agree with the report.
            self.assertEqual(w.getnframes(), int(m.group(2)))
            data = w.readframes(w.getnframes())
            samples = struct.unpack('<%dh' % (len(data) // 2), data)
            self.assertEqual(max(abs(s) for s in samples), int(m.group(3)))


if __name__ == '__main__':
    unittest.main()
