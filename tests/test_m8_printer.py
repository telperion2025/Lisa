"""M8 step 857: the printer setting draws ImageWriter pages to PNG or PDF.

pascal/src/imagewriter.pas (lisarun --printer FILE.png / FILE.pdf) is
checked dot for dot against scripts/imagewriter-to-png.py on a stream
that uses every code the Office System's ImageWriter driver sends:
graphics at several pitches, repeats, head moves, margins, line feeds
forwards and back, and a form feed to a second page.
"""
import importlib.util
import os
import subprocess
import tempfile
import unittest
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IWTEST = os.path.join(ROOT, 'build', 'iwtest')


def load_reference():
    spec = importlib.util.spec_from_file_location(
        'iw2png', os.path.join(ROOT, 'scripts', 'imagewriter-to-png.py'))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def read_png_bits(path):
    """Returns rows of 0/1 (1 = ink) from a 1-bit grey PNG."""
    data = open(path, 'rb').read()
    assert data[:8] == b'\x89PNG\r\n\x1a\n'
    i, idat, w, h = 8, b'', 0, 0
    while i < len(data):
        n = int.from_bytes(data[i:i + 4], 'big')
        kind = data[i + 4:i + 8]
        body = data[i + 8:i + 8 + n]
        crc = int.from_bytes(data[i + 8 + n:i + 12 + n], 'big')
        assert zlib.crc32(kind + body) == crc, kind
        if kind == b'IHDR':
            w, h = int.from_bytes(body[0:4], 'big'), int.from_bytes(body[4:8], 'big')
            assert body[8] == 1 and body[9] == 0
        elif kind == b'IDAT':
            idat += body
        i += 12 + n
    raw = zlib.decompress(idat)
    stride = (w + 7) // 8 + 1
    rows = []
    for y in range(h):
        line = raw[y * stride:(y + 1) * stride]
        assert line[0] == 0
        rows.append(bytes(0 if line[1 + (x >> 3)] & (0x80 >> (x & 7)) else 1
                          for x in range(w)))
    return rows


def sample_stream():
    g = bytes(range(1, 256, 7))
    out = bytearray(b'\x1bc\x1bP\x1bT16')
    out += b'\x1bL010\x1bF0040' + b'\x1bG%04d' % len(g) + g + b'\r\n'
    out += b'\x1bn' + b'\x1bS0005' + bytes([0xFF, 0x81, 0x81, 0x81, 0xFF]) + b'\r\n'
    out += b'\x1bq\x1bg002' + bytes(range(16)) + b'\r\n'
    out += b'\x1bE\x1bV0100\xaa' + b'\r\n\n\n'
    out += b'\x1br\n\x1bf' + b'\x1bp\x1bV0030\x0f\r'
    out += b'\x1bN\x1bF0200\x1bG0003\xff\xff\xff\r\n'
    out += b'\x0c'
    out += b'\x1bP\x1bT24' + b'\x1bV0200\x81\r\n' * 3
    return bytes(out)


@unittest.skipUnless(os.path.exists(IWTEST), 'make build/iwtest first')
class TestImageWriterPages(unittest.TestCase):
    def test_png_matches_reference_and_pdf_is_whole(self):
        ref = load_reference()
        data = sample_stream()
        want = ref.render(data)
        self.assertEqual(len(want), 2)
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, 'job.iw')
            open(src, 'wb').write(data)
            out = subprocess.run([IWTEST, src, os.path.join(d, 'page')],
                                 capture_output=True, text=True, check=True).stdout
            self.assertIn('2 pages', out)
            for n, page in enumerate(want, 1):
                got = read_png_bits(os.path.join(d, 'page-%d.png' % n))
                self.assertEqual(len(got), ref.H)
                self.assertEqual(len(got[0]), ref.W)
                for y in range(ref.H):
                    self.assertEqual(got[y], bytes(page[y]), 'page %d row %d' % (n, y))
            pdf = open(os.path.join(d, 'page.pdf'), 'rb').read()
            self.assertTrue(pdf.startswith(b'%PDF-1.4'))
            self.assertTrue(pdf.rstrip().endswith(b'%%EOF'))
            self.assertIn(b'/Count 2', pdf)
            self.assertEqual(pdf.count(b'/Subtype /Image'), 2)
            # The xref offsets point at the objects.
            start = int(pdf[pdf.rindex(b'startxref') + 10:].split()[0])
            xref = pdf[start:].split(b'\n')
            count = int(xref[1].split()[1])
            for k in range(1, count):
                off = int(xref[2 + k][:10])
                self.assertTrue(pdf[off:].startswith(b'%d 0 obj' % k), k)
            # Each page image inflates to a full page of bits.
            for chunk in pdf.split(b'>>\nstream\n')[1:]:
                body = chunk.split(b'\nendstream')[0]
                if body.startswith(b'q '):
                    continue
                self.assertEqual(len(zlib.decompress(body)), (ref.W + 7) // 8 * ref.H)

    def test_text_lines_match_reference(self):
        # As Xenix's lpr sends a listing: plain text, CR LF, then a pitch
        # change and more text, then a form feed.
        ref = load_reference()
        data = (b'Printed from Xenix on the Lisa\r\n'
                b'  ~!@#$%^&*()_+{}|:"<>? 0123456789\r\n'
                b'\x1bN10 characters an inch\r\n\x0c')
        want = ref.render(data)
        self.assertEqual(len(want), 1)
        # The first line has ink in its first cell row band only.
        self.assertTrue(any(any(want[0][y]) for y in range(0, 24)))
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, 'job.iw')
            open(src, 'wb').write(data)
            subprocess.run([IWTEST, src, os.path.join(d, 'page')],
                           capture_output=True, text=True, check=True)
            got = read_png_bits(os.path.join(d, 'page-1.png'))
            for y in range(ref.H):
                self.assertEqual(got[y], bytes(want[0][y]), 'row %d' % y)


if __name__ == '__main__':
    unittest.main()
