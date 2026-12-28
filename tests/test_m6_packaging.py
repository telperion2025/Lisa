"""M6 steps 795-796: pip-installable package metadata and the lisa-emu
console entry point.

pyproject.toml names the package, its version and the lisa-emu script;
the script's function runs --version, --help and disasm, and run finds
build/lisarun. (A real install into a fresh venv is in the worklog:
pip install . then lisa-emu --version, lisa-emu run.)
"""
import io
import os
import re
import contextlib
import unittest

from lisa_emu import cli

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class TestPackaging(unittest.TestCase):
    def test_pyproject_metadata(self):
        # The version must be the same in both places.
        text = open(os.path.join(ROOT, 'pyproject.toml')).read()
        self.assertIn('name = "lisa-emu"', text)
        self.assertIn('version = "%s"' % cli.VERSION, text)
        self.assertIn('lisa-emu = "lisa_emu.cli:main"', text)
        self.assertIn('include = ["lisa_emu*"]', text)
        self.assertRegex(text, r'build-backend = "setuptools.build_meta"')

    def run_cli(self, *args):
        # Catch what the command prints.
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = cli.main(list(args))
        return rc, out.getvalue()

    def test_version_and_help(self):
        rc, out = self.run_cli('--version')
        self.assertEqual((rc, out.strip()), (0, 'lisa-emu ' + cli.VERSION))
        rc, out = self.run_cli('--help')
        self.assertEqual(rc, 0)
        self.assertIn('lisa-emu run', out)

    def test_disasm(self):
        rc, out = self.run_cli('disasm', '4e75', '4e71')
        # $4E75 and $4E71, with their addresses.
        self.assertEqual(rc, 0)
        self.assertTrue(re.search(r'000000\s+4e75\s+RTS', out), out)
        self.assertTrue(re.search(r'000002\s+4e71\s+NOP', out), out)

    def test_unknown_command(self):
        with contextlib.redirect_stderr(io.StringIO()):
            # 2 is the usual code for a wrong command line.
            self.assertEqual(cli.main(['frobnicate']), 2)

    @unittest.skipUnless(os.path.exists(os.path.join(ROOT, 'build', 'lisarun')), 'make first')
    def test_finds_lisarun(self):
        old = os.getcwd()
        try:
            os.chdir(ROOT)
            self.assertTrue(cli.find_lisarun().endswith(os.path.join('build', 'lisarun')))
        finally:
            os.chdir(old)


if __name__ == '__main__':
    unittest.main()
