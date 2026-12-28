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
    """Loads the Python version of the printer. Its file name has dashes, so a
    plain import does not work."""
    spec = importlib.util.spec_from_file_location(
        'iw2png', os.path.join(ROOT, 'scripts', 'imagewriter-to-png.py'))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def read_png_bits(path):
    """Returns rows of 0/1 (1 = ink) from a 1-bit grey PNG."""
    data = open(path, 'rb').read()
    # Every PNG begins with these eight bytes.
    assert data[:8] == b'\x89PNG\r\n\x1a\n'
    i, idat, w, h = 8, b'', 0, 0
    while i < len(data):
        # A chunk has a length, a name, its data and a checksum.
        n = int.from_bytes(data[i:i + 4], 'big')
        kind = data[i + 4:i + 8]
        body = data[i + 8:i + 8 + n]
        crc = int.from_bytes(data[i + 8 + n:i + 12 + n], 'big')
        assert zlib.crc32(kind + body) == crc, kind
        if kind == b'IHDR':
            w, h = int.from_bytes(body[0:4], 'big'), int.from_bytes(body[4:8], 'big')
            # One bit for each dot, in grey.
            assert body[8] == 1 and body[9] == 0
        elif kind == b'IDAT':
            idat += body
        i += 12 + n
    raw = zlib.decompress(idat)
    # Each row has a byte in front that names its filter.
    stride = (w + 7) // 8 + 1
    rows = []
    for y in range(h):
        line = raw[y * stride:(y + 1) * stride]
        # 0 means no filter.
        assert line[0] == 0
        rows.append(bytes(0 if line[1 + (x >> 3)] & (0x80 >> (x & 7)) else 1
                          for x in range(w)))
    return rows


def sample_stream():
    # Some bytes with many different patterns.
    g = bytes(range(1, 256, 7))
    # Reset, 160 dots to the inch across, and lines 16/144 of an inch high.
    out = bytearray(b'\x1bc\x1bP\x1bT16')
    # A margin, a place to begin, and graphics.
    out += b'\x1bL010\x1bF0040' + b'\x1bG%04d' % len(g) + g + b'\r\n'
    # Another width, with the same column 5 times.
    out += b'\x1bn' + b'\x1bS0005' + bytes([0xFF, 0x81, 0x81, 0x81, 0xFF]) + b'\r\n'
    # Graphics counted in groups of 8.
    out += b'\x1bq\x1bg002' + bytes(range(16)) + b'\r\n'
    # One pattern 100 times, and three lines down.
    out += b'\x1bE\x1bV0100\xaa' + b'\r\n\n\n'
    # Paper backwards for one line, then forwards again.
    out += b'\x1br\n\x1bf' + b'\x1bp\x1bV0030\x0f\r'
    # Printing over what is there.
    out += b'\x1bN\x1bF0200\x1bG0003\xff\xff\xff\r\n'
    # The next page.
    out += b'\x0c'
    # Three lines that touch each other.
    out += b'\x1bP\x1bT24' + b'\x1bV0200\x81\r\n' * 3
    return bytes(out)


@unittest.skipUnless(os.path.exists(IWTEST), 'make build/iwtest first')
class TestImageWriterPages(unittest.TestCase):
    def test_png_matches_reference_and_pdf_is_whole(self):
        ref = load_reference()
        data = sample_stream()
        want = ref.render(data)
        # The form feed made a second page.
        self.assertEqual(len(want), 2)
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, 'job.iw')
            open(src, 'wb').write(data)
            out = subprocess.run([IWTEST, src, os.path.join(d, 'page')],
                                 capture_output=True, text=True, check=True).stdout
            self.assertIn('2 pages', out)
            # Compare every page row by row.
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
            # The end of the file says where the table of objects is.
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
                    continue           # the drawing commands, not the picture
                self.assertEqual(len(zlib.decompress(body)), (ref.W + 7) // 8 * ref.H)

    def assert_pascal_matches(self, ref, data):
        """Renders data with both renderers; returns the Python pages."""
        want = ref.render(data)
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, 'job.iw')
            open(src, 'wb').write(data)
            subprocess.run([IWTEST, src, os.path.join(d, 'page')],
                           capture_output=True, text=True, check=True)
            for n, page in enumerate(want, 1):
                got = read_png_bits(os.path.join(d, 'page-%d.png' % n))
                for y in range(ref.H):
                    self.assertEqual(got[y], bytes(page[y]), 'page %d row %d' % (n, y))
        return want

    def test_text_lines_match_reference(self):
        # As Xenix's lpr sends a listing: plain text, CR LF, then a pitch
        # change and more text, then a form feed.
        ref = load_reference()
        data = (b'Printed from Xenix on the Lisa\r\n'
                b'  ~!@#$%^&*()_+{}|:"<>? 0123456789\r\n'
                b'\x1bN10 characters an inch\r\n\x0c')
        want = self.assert_pascal_matches(ref, data)
        self.assertEqual(len(want), 1)
        # The page is a list of rows, with a 1 for every dot of ink.
        page = want[0]

        def band(top):          # a line's ink: rows top .. top+23
            return [page[y] for y in range(top, top + 24)]

        # Each line's glyphs (ten rows, 1/72 inch apart) stay in the first
        # 20 of its 24 dot rows, so no line runs into the next.
        for top in (0, 24, 48):
            rows = band(top)
            self.assertTrue(any(any(r) for r in rows[:20]), top)
            self.assertFalse(any(any(r) for r in rows[20:]), top)

        def right(top):         # the rightmost inked column of a line
            return max(x for r in band(top) for x in range(ref.W) if r[x])

        # 30 characters at 12 an inch (13.3 dots of 1/160 inch each) on
        # the first line; 21 at 10 an inch (16 dots each) after ESC N.
        self.assertLessEqual(right(0), 30 * 160 / 12)
        self.assertGreater(right(0), 29 * 160 / 12)
        self.assertLessEqual(right(48), 21 * 16)
        self.assertGreater(right(48), 20 * 16)

    def test_repeat_draws_the_character(self):
        # ESC R nnn c prints c nnn times, the same as sending it nnn times.
        ref = load_reference()
        got = self.assert_pascal_matches(ref, b'>\x1bR005X<\r\n')
        self.assertEqual(got, ref.render(b'>XXXXX<\r\n'))
        # The code is not a letter, so only the A is left.
        # A non-printing c draws nothing but still moves past the code.
        self.assertEqual(ref.render(b'\x1bR005\x01A\r\n'), ref.render(b'A\r\n'))

    def test_negative_counts_end(self):
        # ESC G-010 took -10 as the count and stepped back over the code,
        # so both renderers looped for ever. A signed count is no count.
        ref = load_reference()
        for code in (b'G-010', b'S-010', b'g-01', b'V-0105'):
            with self.subTest(code):
                # Both programs must come to an end by themselves. The time
                # limit catches a loop.
                data = b'\x1b' + code + b'A\r\n'
                with tempfile.TemporaryDirectory() as d:
                    src = os.path.join(d, 'job.iw')
                    open(src, 'wb').write(data)
                    subprocess.run([IWTEST, src, os.path.join(d, 'page')],
                                   capture_output=True, text=True, check=True, timeout=30)
                self.assertEqual(len(ref.render(data)), 1)

    def test_counts_with_other_bytes_match_reference(self):
        # A count with a control code in it (here the next ESC, or 01) is no
        # count in either renderer; Pascal's Trim used to drop the code and
        # read 932 or 4 where the Python reference read 0.
        ref = load_reference()
        # Four codes whose number has another code or a space in it.
        for data in (b'\x1bG932\x1bDAB\r\n', b'\x1bF04\x01\x1bZAB\r\n',
                     b'\x1bF8\t\x1e\x1b:AB\r\n', b'\x1bG 2 \xff\xffAB\r\n'):
            with self.subTest(data):
                self.assert_pascal_matches(ref, data)

    def test_reset_restores_power_on_settings(self):
        # After ESC c, text is back at 12 characters an inch with 1/6 inch
        # line feeds and no margin, as if the codes before it never came.
        ref = load_reference()
        # Change the pitch, the line height, the margin and the direction, and
        # then take all of it back.
        data = b'\x1bP\x1bT40\x1bL020\x1br\x1bcCD\r\nEF\r\n'
        got = self.assert_pascal_matches(ref, data)
        self.assertEqual(got, ref.render(b'CD\r\nEF\r\n'))

    def test_european_letters_by_country_switch(self):
        # The Office System's driver prints a European letter by setting
        # the country in switch 1 (ESC Z 7 0 clears bits 0-2, ESC D n 0
        # sets country n), sending one of # @ [ \ ] ` { | } ~ and going
        # back to the US (LibPr-cidev, CiEuropeanOut and CiSetCntry).
        ref = load_reference()
        # Numbers of the countries: 1 France, 4 Germany, 5 Sweden, 6 Italy, 7
        # Spain, and 0 is the US.
        # Lisa character: (country, code) as CiEuropeanOut sends it
        driver = {
            'Ä': (4, 0x5B), 'Å': (5, 0x5D), 'Ñ': (7, 0x5C), 'Ö': (4, 0x5C),
            'Ü': (4, 0x5D), 'à': (1, 0x7B), 'ä': (4, 0x7B), 'å': (5, 0x7D),
            'ç': (1, 0x5C), 'é': (1, 0x5D), 'è': (1, 0x7D), 'ì': (1, 0x7E),
            'ñ': (7, 0x7C), 'ò': (1, 0x7C), 'ö': (4, 0x7C), 'ù': (1, 0x60),
            'ü': (4, 0x7D), '°': (1, 0x5B), '£': (1, 0x23), '§': (1, 0x40),
            'ß': (4, 0x7E), '¨': (6, 0x7E), '¿': (7, 0x5D), '¡': (7, 0x5B),
        }
        font = ref.load_font()

        def send(country, code):
            # Go to the country, print the code, and go back to the US.
            return (b'\x1bZ\x07\x00' + (b'\x1bD%c\x00' % country if country else b'')
                    + bytes([code]) + b'\x1bZ\x07\x00')

        # All the letters on one line, for both programs.
        data = b''.join(send(c, k) for c, k in driver.values()) + b'\r\n'
        self.assert_pascal_matches(ref, data)
        for letter, (country, code) in driver.items():
            self.assertIn(ord(letter), font, letter)
            self.assertNotEqual(font[ord(letter)], font.get(code), letter)
            # the letter prints the same as its own glyph would
            self.assertEqual(ref.render(send(country, code) + b'\r\n'),
                             render_glyph(ref, ord(letter)), letter)
        # back in the US set the codes print as themselves
        self.assertEqual(ref.render(send(0, 0x5B) + b'\r\n'), ref.render(b'[\r\n'))


def render_glyph(ref, code):
    """Renders one glyph from the font, as an ASCII character would be."""
    saved = ref.load_font
    font = saved()
    try:
        # Put the glyph in the place of the letter A for a moment, and print
        # an A.
        ref.load_font = lambda: {**font, 0x41: font[code]}
        return ref.render(b'A\r\n')
    finally:
        ref.load_font = saved


if __name__ == '__main__':
    unittest.main()
