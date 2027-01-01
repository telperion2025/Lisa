"""lisarun with broken input and unwritable outputs: a floppy image it cannot
read, an input script it cannot parse, and --sound, --screen, --pram and
--save-state paths it cannot write. Each is reported as one lisarun: line
and a non-zero exit, never a Free Pascal exception dump; and an output
that cannot be written no longer stops the run before the hard disk is
saved; and a --clock day the month does not have is refused. The ROM is the stand-in from test_synth_rom_option.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE)."""
import os
import struct
import subprocess
import tempfile
import unittest

from test_synth_rom_option import LISARUN, ROOT, stand_in, write_pair


class TestBadInputs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Without the compiled program there is nothing to test.
        if not os.path.exists(LISARUN):
            raise unittest.SkipTest('build/lisarun not built')
        cls.tmp = tempfile.TemporaryDirectory()
        cls.d = cls.tmp.name
        # The stand-in ROM is a loop at the reset address, so the machine runs
        # but does nothing.
        write_pair(cls.d, 'synth_boot', stand_in(0xFE0040))

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def run_lisa(self, *args):
        """Runs lisarun with the stand-in ROM for a short time."""
        return subprocess.run([LISARUN, '--boot-rom', 'S', '--synth-rom-dir', self.d,
                               '--steps', '3000', *args],
                              capture_output=True, text=True, cwd=ROOT)

    def path(self, name, data=None):
        """A path in the test folder. With data the file is written, too."""
        p = os.path.join(self.d, name)
        if data is not None:
            with open(p, 'wb') as f:
                f.write(data)
        return p

    def assertClean(self, r, flag, what):
        """The program ended with one line about the option, and not with a
        crash."""
        self.assertNotEqual(r.returncode, 0, r.stderr)
        self.assertNotIn('unhandled exception', r.stderr)
        self.assertIn(f'lisarun: {flag}: ', r.stderr)
        self.assertIn(what, r.stderr)

    def test_bad_floppy_images(self):
        # A DC42 header whose name is longer than the format allows.
        dc42 = bytearray(84)
        dc42[0] = 200                       # name longer than 63
        dc42[82] = 1
        cases = {
            'empty.img': (b'', 'unsupported raw Sony image size: 0'),
            'name.dc42': (bytes(dc42) + bytes(409600), 'bad name length'),
        # One with a size that is not a multiple of 512.
        }
        odd = bytearray(84)
        odd[82] = 1
        struct.pack_into('>II', odd, 64, 1000, 0)
        cases['odd.dc42'] = (bytes(odd) + bytes(1000), 'not sector-aligned')
        for name, (data, what) in cases.items():
            with self.subTest(name):
                r = self.run_lisa('--disk', self.path(name, data))
                self.assertClean(r, '--disk', what)

    def test_bad_input_scripts(self):
        r = self.run_lisa('--input', os.path.join(self.d, 'missing.txt'))
        self.assertClean(r, '--input', 'missing.txt')
        r = self.run_lisa('--input', self.path('words.txt', b'garbage line\n'))
        # The message must say in which line the mistake is.
        self.assertClean(r, '--input', 'input line 1')
        r = self.run_lisa('--input', self.path('short.txt', b'# comment\n10 key 1A\n'))
        self.assertClean(r, '--input', 'input line 2: key needs more words')

    def test_script_insert_of_a_bad_image_goes_on(self):
        # A mistake while the script runs only leaves a note.
        img = self.path('empty2.img', b'')
        r = self.run_lisa('--disk', '', '--input', self.path('ins.txt', f'10 insert {img}\n'.encode()))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn('input: insert: empty2.img: unsupported raw Sony image size', r.stderr)

    def test_clock_days_the_month_lacks(self):
        for day in ('1985-02-29', '1984-04-31', '1990-06-31T10:00'):
            # February 29 in a year without one, and 31 in months of 30 days.
            with self.subTest(day):
                r = self.run_lisa('--clock', day)
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertNotIn('unhandled exception', r.stderr)
                self.assertIn('argument --clock', r.stderr)
        # A leap year is fine.
        r = self.run_lisa('--clock', '1984-02-29')
        self.assertEqual(r.returncode, 0, r.stderr)
        # The same check for the settings file.
        settings = self.path('leap.settings', b'clock = 1985-02-29\n')
        r = self.run_lisa('--settings', settings)
        self.assertNotIn('unhandled exception', r.stderr)
        self.assertIn('clock must be', r.stderr)

    def test_script_screen_to_a_missing_folder_goes_on(self):
        bad = os.path.join(self.d, 'no-such-folder', 'x.pbm')
        r = self.run_lisa('--input', self.path('scr.txt', f'100 screen {bad}\n'.encode()))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn('input: screen: ', r.stderr)

    def test_dump_across_the_top_of_memory_ends(self):
        # FFFFFFF0 + 20 wrapped round to 10, so the dump ran on through 4 GB
        r = subprocess.run([LISARUN, '--boot-rom', 'S', '--synth-rom-dir', self.d, '--steps', '10',
                            '--dump', 'FFFFFFF0:20'], capture_output=True, text=True, cwd=ROOT,
                           timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(r.stdout.splitlines()), 2, r.stdout[:500])

    def test_unwritable_outputs(self):
        # None of these options can write into a folder that does not exist.
        bad = os.path.join(self.d, 'no-such-folder', 'out')
        for flag in ('--sound', '--screen', '--pram', '--save-state', '--printer'):
            with self.subTest(flag):
                r = self.run_lisa(flag, bad)
                self.assertClean(r, flag, '')

    def test_hard_disk_saved_after_an_unwritable_output(self):
        # The stand-in ROM writes nothing to the ProFile, so check the order
        # instead: the hard disk's report and save come after the failed output.
        hd = self.path('hd.img', bytes(5175296))
        r = self.run_lisa('--hd', hd, '--screen', os.path.join(self.d, 'no-such-folder', 'x.pbm'))
        self.assertClean(r, '--screen', '')
        self.assertIn('profile: 0 blocks read', r.stderr)

    def test_debugger_shows_no_bytes(self):
        # m ADDR 0 used to run through 4 GB
        r = subprocess.run([LISARUN, '--boot-rom', 'S', '--synth-rom-dir', self.d, '--disk', '',
                            '--steps', '3000', '--debug'], input='m 100 0\nq\n',
                           capture_output=True, text=True, cwd=ROOT, timeout=30)
        self.assertEqual(r.returncode, 0, r.stderr)


if __name__ == '__main__':
    unittest.main()
