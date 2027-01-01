#!/usr/bin/env python3
"""lisa-type.py - print lisarun input-script key events that type TEXT.

    scripts/lisa-type.py 'Hello, Lisa.' [GAP]

Each character becomes a key down GAP steps after the last key (default
150000) and a key up HOLD (30000) steps later, all relative (+N) so they
follow the previous event. A longer hold makes the OS repeat the key. Keycodes are the
Lisa's (drrr nnnn without the d bit), from the Final US layout in
LISA_OS/LIBHW/LEGENDS.TEXT: the Primary table starts at keycode $40.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import sys

# The characters of the keys from 40 (hexadecimal) on, without and with Shift.
# A zero is a key without a character.
PRIMARY = ("-=\\\x00p\x08\x03\x00" "\r0\x00\x00/1\x00\x00" "90uijk[]" "ml;' ,.o"
           "e6785rty" "`fghvcbn" "a2341qsw" "\tzxd\x00\x00\x00\x00")
SHIFTED = ("_+|\x00P\x08\x03\x00" "\r0\x00\x00?1\x00\x00" "()UIJK{}" 'ML:" <>O'
           "E^&*%RTY" "~FGHVCBN" "A@#$!QSW" "\tZXD\x00\x00\x00\x00")
SHIFT = 0x7E                            # the keycode of Shift
HOLD = 30000                            # steps that a key stays down


def events(text, gap):
    """The input script's lines that type a text."""
    out = []
    for ch in text:
        if ch == "\n":
            ch = "\r"
        if ch in PRIMARY:
            code, shift = 0x40 + PRIMARY.index(ch), False
        elif ch in SHIFTED:
            code, shift = 0x40 + SHIFTED.index(ch), True
        else:
            raise SystemExit("no key for %r" % ch)
        # Shift goes down before the key and up after it.
        if shift:
            out.append("+%d key %02X down" % (gap, SHIFT))
        out.append("+%d key %02X down" % (HOLD if shift else gap, code))
        out.append("+%d key %02X up" % (HOLD, code))
        if shift:
            out.append("+%d key %02X up" % (HOLD, SHIFT))
    return out


if __name__ == "__main__":
    gap = int(sys.argv[2]) if len(sys.argv) > 2 else 150000
    print("\n".join(events(sys.argv[1], gap)))
