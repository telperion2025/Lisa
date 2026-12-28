"""Tests for scripts/wayfarer-helper.py: the page simplifier and the
picture encoding, offline.  Run: python3 tests/test_wayfarer_helper.py"""
import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    'wayfarer_helper', os.path.join(HERE, '..', 'scripts', 'wayfarer-helper.py'))
wh = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wh)


class TestHelper(unittest.TestCase):
    def page(self):
        """The test page, simplified as if it had come from a web server."""
        with open(os.path.join(HERE, 'wayfarer', 'index.html'), encoding='utf-8') as f:
            return wh.simplify(f.read(), 'http://127.0.0.1:8099/index.html')

    def test_title_links_and_styles(self):
        w = self.page()
        self.assertEqual(w.title, 'Wayfarer test page')
        self.assertEqual(w.links, ['http://127.0.0.1:8099/', 'http://127.0.0.1:8099/second.html',
                                   'http://127.0.0.1:8099/second.html'])
        lines = [l for l in w.lines if l is not None]
        # Lines with x are text. Put them together to find words that go
        # across two lines.
        text = ''.join(l[1:] for l in lines if l.startswith('x'))
        self.assertIn('Hello, Lisa', text)
        self.assertNotIn('scripts are dropped', text)
        self.assertIn('"curly quoted" -- all in ASCII', text)
        self.assertIn('s4', lines)          # the h1
        self.assertIn('s16', lines)         # code and pre
        self.assertIn('r', lines)           # the hr
        self.assertIn('q1', lines)          # the list's indent
        self.assertEqual(len(w.pictures), 1)
        # Only printable ASCII, and no line longer than the Lisa takes.
        for l in lines:
            self.assertTrue(all(32 <= ord(c) < 127 for c in l), l)
            self.assertLessEqual(len(l), 255)

    # What a person types, and what it becomes.
    def test_addresses(self):
        self.assertEqual(wh.address_to_url('example.com'), 'https://example.com')
        self.assertEqual(wh.address_to_url('127.0.0.1:8099/a.html'), 'http://127.0.0.1:8099/a.html')
        self.assertEqual(wh.address_to_url('apple lisa'), wh.SEARCH + 'apple+lisa')
        # The search page wraps its links, and they have to be unwrapped.
        self.assertEqual(wh.unwrap_redirect(
            'https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2Fx&rut=1'),
            'https://example.org/x')

    def test_rows_round_trip(self):
        # Zeros, ones, mixed bytes, and a row with zeros at the end.
        for row in (bytes(10), bytes([255] * 10), bytes(range(0, 250, 25)), bytes([1, 2, 3, 0, 0, 0, 0, 0])):
            s = wh.encode_row(row)
            self.assertTrue(all(c in '-' or 48 <= ord(c) <= 111 for c in s), s)
            self.assertEqual(wh.decode_row(s, len(row)), row)

    @unittest.skipIf(wh.Image is None, 'no Pillow')
    def test_picture(self):
        with open(os.path.join(HERE, 'wayfarer', 'picture.png'), 'rb') as f:
            lines, used = wh.picture_lines(f.read(), 544, 28000)
        self.assertEqual(lines[0], 'i400,160')     # 240 rows, 2/3 for the Lisa's pixels
        # The size, and one line for each row.
        self.assertEqual(len(lines), 161)
        # 400 dots are 50 bytes.
        self.assertEqual(used, 50 * 160)
        # With less memory the picture must become smaller.
        small, used = wh.picture_lines(open(os.path.join(HERE, 'wayfarer', 'picture.png'), 'rb').read(),
                                       544, 2000)
        self.assertLessEqual(used, 2000)


if __name__ == '__main__':
    unittest.main()
