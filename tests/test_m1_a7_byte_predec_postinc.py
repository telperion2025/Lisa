"""68000 byte predecrement/postincrement on A7 keeps stack word-aligned."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.core.cpu import Emu68k


def _ea(cpu, d, a, mode, reg, size, pc=0x2000):
    """Works out an address the way an instruction does, which also changes
    the register. Size 0 is a byte, 1 a word and 2 a long. The result is where
    the operand is, and the next PC."""
    return cpu._ea(d, a, mode, reg, size, pc)


def test_a7_byte_postincrement_adjusts_by_two():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8
    a[7] = 0x100

    # Mode 3 is (An)+.
    c, _ = _ea(cpu, d, a, mode=3, reg=7, size=0)

    # The byte is at the old address, but the stack pointer moves by 2 to stay
    # even.
    assert c == ("m", 0x100)
    assert a[7] == 0x102


def test_a7_byte_predecrement_adjusts_by_two():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8
    a[7] = 0x100

    # Mode 4 is -(An).
    c, _ = _ea(cpu, d, a, mode=4, reg=7, size=0)

    assert c == ("m", 0x0FE)
    assert a[7] == 0x0FE


def test_a7_word_predec_postinc_adjusts_by_two():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8

    a[7] = 0x100
    c1, _ = _ea(cpu, d, a, mode=3, reg=7, size=1)
    assert c1 == ("m", 0x100)
    assert a[7] == 0x102

    a[7] = 0x100
    c2, _ = _ea(cpu, d, a, mode=4, reg=7, size=1)
    assert c2 == ("m", 0x0FE)
    assert a[7] == 0x0FE


# Any other address register moves by 1.
def test_a1_byte_predec_postinc_adjusts_by_one_not_two():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8

    a[1] = 0x100
    c1, _ = _ea(cpu, d, a, mode=3, reg=1, size=0)
    assert c1 == ("m", 0x100)
    assert a[1] == 0x101

    a[1] = 0x100
    c2, _ = _ea(cpu, d, a, mode=4, reg=1, size=0)
    assert c2 == ("m", 0x0FF)
    assert a[1] == 0x0FF


def test_a7_long_predec_postinc_adjusts_by_four():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8

    a[7] = 0x100
    c1, _ = _ea(cpu, d, a, mode=3, reg=7, size=2)
    assert c1 == ("m", 0x100)
    assert a[7] == 0x104

    a[7] = 0x100
    c2, _ = _ea(cpu, d, a, mode=4, reg=7, size=2)
    assert c2 == ("m", 0x0FC)
    assert a[7] == 0x0FC


# The same for the second function, which the floating point instructions use.
# It gets a number of bytes.
def test_ea_fp_a7_byte_predec_postinc_adjusts_by_two():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8

    a[7] = 0x100
    c1, _ = cpu._ea_fp(d, a, mode=3, reg=7, nbytes=1, pc=0x2000)
    assert c1 == ("m", 0x100)
    assert a[7] == 0x102

    a[7] = 0x100
    c2, _ = cpu._ea_fp(d, a, mode=4, reg=7, nbytes=1, pc=0x2000)
    assert c2 == ("m", 0x0FE)
    assert a[7] == 0x0FE


def test_ea_fp_a1_byte_predec_postinc_adjusts_by_one():
    cpu = Emu68k(bytearray(0x1000))
    d = [0] * 8
    a = [0] * 8

    a[1] = 0x100
    c1, _ = cpu._ea_fp(d, a, mode=3, reg=1, nbytes=1, pc=0x2000)
    assert c1 == ("m", 0x100)
    assert a[1] == 0x101

    a[1] = 0x100
    c2, _ = cpu._ea_fp(d, a, mode=4, reg=1, nbytes=1, pc=0x2000)
    assert c2 == ("m", 0x0FF)
    assert a[1] == 0x0FF
