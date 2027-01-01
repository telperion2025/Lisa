"""lisa-emu: the command installed with the Python package.

    lisa-emu run [LISARUN ARGS...]   run the Free Pascal emulator, lisarun
    lisa-emu rom-trace [ARGS...]     trace the boot ROM on the Python
                                     reference core (lisa_emu.tools.rom_boot_trace)
    lisa-emu disasm HEX...           disassemble 68000 words
    lisa-emu --version

The emulator itself is lisarun, built from pascal/ with `make` (Free
Pascal and SDL2); this package is the Python reference core and its
tools. `lisa-emu run` finds lisarun in $LISARUN, then build/lisarun in
the current folder or the source tree this package came from, then on
the PATH.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
from __future__ import annotations

import os
import shutil
import sys

__all__ = ['main', 'find_lisarun']

VERSION = '0.1.0'


def find_lisarun() -> str | None:
    """The path of the lisarun program, or None. The places are tried in the
    order given at the top of this file."""
    env = os.environ.get('LISARUN')
    if env and os.access(env, os.X_OK):
        return env
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    for base in (os.getcwd(), here):
        cand = os.path.join(base, 'build', 'lisarun')
        if os.access(cand, os.X_OK):
            return cand
    return shutil.which('lisarun')


def main(argv: list[str] | None = None) -> int:
    """Runs one subcommand and returns the exit code. argv is for tests; the
    real command line is taken otherwise."""
    args = list(sys.argv[1:] if argv is None else argv)
    if not args or args[0] in ('-h', '--help', 'help'):
        print(__doc__.strip())
        return 0
    # The rest is handed on as it is to whichever tool it is for.
    cmd, rest = args[0], args[1:]
    if cmd == '--version':
        print('lisa-emu', VERSION)
        return 0
    if cmd == 'run':
        exe = find_lisarun()
        if exe is None:
            print('lisa-emu: lisarun not found: build it with make (Free Pascal and SDL2), '
                  'or set LISARUN', file=sys.stderr)
            return 2
        # Does not come back: lisarun takes the place of this process, so
        # signals and the exit code are its own.
        os.execv(exe, [exe] + rest)
    if cmd == 'rom-trace':
        from lisa_emu.tools import rom_boot_trace
        # The tracer reads its options from sys.argv.
        sys.argv = ['lisa-emu rom-trace'] + rest
        return rom_boot_trace.main()
    if cmd == 'disasm':
        from lisa_emu.tools.disasm import disassemble_68k
        words = bytearray.fromhex(''.join(rest))
        # One instruction is at least one word. The ten zero bytes keep the
        # disassembler from running off the end when the last one is cut
        # short.
        n = max(1, len(words) // 2)
        for addr, raw, text in disassemble_68k(words + bytes(10), 0, n):
            if addr >= len(words):
                break
            print('%06x  %-20s %s' % (addr, bytes(raw).hex(), text))
        return 0
    print('lisa-emu: unknown command %r (lisa-emu --help)' % cmd, file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main())
