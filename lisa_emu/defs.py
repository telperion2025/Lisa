"""lisa_emu.defs — shared 68k ISA/memory layer.

Everything here is used by both the emulator core (:mod:`lisa_emu.core.cpu`)
and the assembler/disassembler tools, so neither layer has to import the
other.  Split out of the SOPHIE BASIC m68k module (2026-12-06).
"""
from __future__ import annotations

import math
from typing import Literal

MEM_SIZE = 0x10000  # legacy 64 KB default (SOPHIE); Lisa uses 24-bit addressing
ADDR_MASK_24 = 0xFFFFFF

class AsmError(ValueError):
    """What the assembler and the emulator raise when something is wrong with
    the program. index and source say where, when that is known."""
    def __init__(self, message: str, index: int | None = None,
                 source: str | None = None) -> None:
        super().__init__(message)
        self.index = index
        self.source = source

def _read_mem(mem: bytearray, addr: int, n: int,
              order: Literal["little", "big"]) -> int:
    """Read ``n`` bytes using 24-bit addressing (no 64 KB wrap)."""
    addr &= ADDR_MASK_24
    return int.from_bytes(bytes(mem[addr + i] for i in range(n)), order)

def _write_mem(mem: bytearray, addr: int, data: bytes) -> None:
    """Write bytes using 24-bit addressing (no 64 KB wrap)."""
    addr &= ADDR_MASK_24
    for i, byte in enumerate(data):
        mem[addr + i] = byte


_68_MAX = 0xFFFFFFFF                    # 32 bits

# The FPU's operand formats: the code in the instruction, the size in memory,
# and the size as an immediate operand, where a byte takes a whole word.
_M68K_FP_FMT = {"L": 0, "S": 1, "X": 2, "P": 3, "W": 4, "D": 5, "B": 6}

_M68K_FP_SIZE = {"B": 1, "W": 2, "L": 4, "S": 4, "D": 8, "X": 12, "P": 12}

_M68K_FP_IMM = {"B": 2, "W": 2, "L": 4, "S": 4, "D": 8, "X": 12, "P": 12}

# The MMU registers that PMOVE reaches: their code in the instruction and
# their size in bytes.
_M68K_MMU_REGS = {
    "TC": (0x10, 4), "SRP": (0x12, 8), "CRP": (0x13, 8),
    "TT0": (0x02, 4), "TT1": (0x03, 4), "MMUSR": (0x18, 2),
}

# The bits of the 68030's MMUSR: bus error, limit, supervisor only, write
# protected, invalid, modified, transparent.
_MMU030_B = 0x8000

_MMU030_L = 0x4000

_MMU030_S = 0x2000

_MMU030_W = 0x0800

_MMU030_I = 0x0400

_MMU030_M = 0x0200

_MMU030_T = 0x0040

# The bits of the 68040's: bus error, global, the two user bits, supervisor
# only, cache mode, modified, write protected, transparent, resident.
_MMU040_B = 0x0800

_MMU040_G = 0x0400

_MMU040_U1 = 0x0200

_MMU040_U0 = 0x0100

_MMU040_S = 0x0080

_MMU040_CM = 0x0060

_MMU040_M = 0x0010

_MMU040_WP = 0x0004

_MMU040_T = 0x0002

_MMU040_R = 0x0001

def _mmu_mask(bits: int) -> int:
    """The lowest so many bits as ones: the offset within a page of that
    size."""
    return 0xFFFFFFFF if bits >= 32 else (1 << bits) - 1

# The constants that FMOVECR gives, by their number in the FPU's table. The
# largest of them are beyond a Python float and become infinity.
_M68K_FP_ROM = {
    0x00: math.pi, 0x0B: math.log10(2.0), 0x0C: math.e,
    0x0D: 1.0 / math.log(2.0), 0x0E: math.log10(math.e),
    0x0F: 0.0, 0x30: math.log(2.0), 0x31: math.log(10.0),
    0x32: 1.0, 0x33: 1e1, 0x34: 1e2, 0x35: 1e4, 0x36: 1e8,
    0x37: 1e16, 0x38: 1e32, 0x39: 1e64, 0x3A: 1e128, 0x3B: 1e256,
    0x3C: 1e512, 0x3D: 1e1024, 0x3E: 1e2048, 0x3F: 1e4096,
}

# The opcodes of the 68020's bit field instructions, without the effective
# address.
_BF68 = {
    "BFTST": 0xE8C0, "BFCHG": 0xEAC0, "BFCLR": 0xECC0,
    "BFSET": 0xEEC0, "BFEXTU": 0xE9C0, "BFEXTS": 0xEBC0,
    "BFFFO": 0xEDC0, "BFINS": 0xEFC0,
}


def fp_cond(cc: int, fpcc: int) -> bool:
    """The 32 conditions of the FPU's branches, from its condition codes (N Z
    I NAN in bits 3 to 0). 0 to 15 say what to do with "not a number"; 16 to
    31 are the same questions but would also raise an exception, which is not
    done here."""
    n = (fpcc >> 3) & 1
    z = (fpcc >> 2) & 1
    nan = fpcc & 1
    if cc == 0x00:
        return False
    if cc == 0x01:
        return bool(z)
    if cc == 0x02:
        return not nan and not z and not n
    if cc == 0x03:
        return not nan and not n
    if cc == 0x04:
        return not nan and bool(n)
    if cc == 0x05:
        return not nan and bool(n or z)
    if cc == 0x06:
        return not nan and not z
    if cc == 0x07:
        return not nan
    if cc == 0x08:
        return bool(nan)
    if cc == 0x09:
        return bool(nan or z)
    if cc == 0x0A:
        return bool(nan or (not z and not n))
    if cc == 0x0B:
        return bool(nan or not n)
    if cc == 0x0C:
        return bool(nan or n)
    if cc == 0x0D:
        return bool(nan or n or z)
    if cc == 0x0E:
        return bool(nan or not z)
    if cc == 0x0F:
        return True
    if cc == 0x10:
        return False
    if cc == 0x11:
        return bool(z)
    if cc == 0x12:
        return not nan and not z and not n
    if cc == 0x13:
        return not nan and not n
    if cc == 0x14:
        return not nan and bool(n)
    if cc == 0x15:
        return not nan and bool(n or z)
    if cc == 0x16:
        return not nan and not z
    if cc == 0x17:
        return not nan
    if cc == 0x18:
        return bool(nan or n or z)
    if cc == 0x19:
        return bool(nan or z)
    if cc == 0x1A:
        return bool(nan or (not n and not z))
    if cc == 0x1B:
        return bool(nan or not n)
    if cc == 0x1C:
        return bool(nan or n)
    if cc == 0x1D:
        return bool(nan or n or z)
    if cc == 0x1E:
        return bool(nan or not z)
    return True

def ext_to_float(raw: int) -> float:
    """The 96-bit extended format as a Python float. raw has the sign in bit
    79, the exponent of 15 bits below it and the 64-bit mantissa, whose top
    bit is the 1 in front of the point."""
    sign = (raw >> 79) & 1
    exp = (raw >> 64) & 0x7FFF
    mant = raw & ((1 << 64) - 1)
    if exp == 0x7FFF:                   # infinity or not a number
        value = math.inf if mant in (0, 1 << 63) else math.nan
    elif exp == 0:                      # denormalized, or zero
        value = math.ldexp(mant / (1 << 63), -16382) if mant else 0.0
    else:
        value = math.ldexp(mant / (1 << 63), exp - 16383)
    return -value if sign else value

def float_to_ext(value: float) -> bytes:
    """The other way: 12 bytes. The two sides use the same layout, which puts
    the unused 16 bits at the front, where a real 68881 has them between the
    exponent and the mantissa."""
    if math.isnan(value):
        raw = (0x7FFF << 64) | (1 << 63) | (1 << 62)
    elif math.isinf(value):
        raw = (0x7FFF << 64) | (1 << 63)
    elif value == 0.0:
        raw = 0
    else:
        sign = 1 if value < 0 else 0
        # frexp gives a mantissa from 0.5 up to 1, the format wants 1 up to 2,
        # so the exponent is one less.
        m, e = math.frexp(abs(value))
        exp = e - 1 + 16383
        if exp >= 0x7FFF:               # too large: infinity
            raw = (sign << 79) | (0x7FFF << 64) | (1 << 63)
        elif exp <= 0:                  # too small: zero with the sign
            raw = sign << 79
        else:
            mant = int(m * (1 << 64) + 0.5)
            # Rounding up reached the next power of two.
            if mant >= (1 << 64):
                mant >>= 1
                exp += 1
            raw = (sign << 79) | (exp << 64) | \
                (mant & ((1 << 64) - 1))
    return raw.to_bytes(12, "big")

def packed_to_float(raw: int) -> float:
    """The packed decimal format as a float: the signs of number and exponent,
    three decimal digits of exponent, one digit before the point and sixteen
    after it, each in four bits."""
    word5 = (raw >> 80) & 0xFFFF
    word4 = (raw >> 64) & 0xFFFF
    frac = raw & ((1 << 64) - 1)
    sign = (word5 >> 15) & 1
    esign = (word5 >> 14) & 1
    ybits = (word5 >> 12) & 3
    exp = ((word5 >> 8) & 0xF) * 100 + \
        ((word5 >> 4) & 0xF) * 10 + (word5 & 0xF)
    intdigit = (word4 >> 12) & 0xF
    if esign and ybits == 3 and exp == 0xFFF:
        if frac == 0 and intdigit == 0:
            value = math.inf
        else:
            return math.nan
    else:
        # Put the 17 digits together as one whole number, then move the point.
        digits = str(intdigit)
        for i in range(16):
            digits += str((frac >> (4 * (15 - i))) & 0xF)
        value = int(digits) / (10.0 ** 16)
        if esign:
            exp = -exp
        try:
            value *= 10.0 ** exp
        except OverflowError:
            value = math.inf
    return -value if sign else value

def float_to_packed(value: float, k: int=0) -> bytes:
    """The other way. k is the FMOVE's k-factor: above 0 the number of digits
    wanted, below 0 the digits after the point."""
    if math.isnan(value):
        word5 = 0x7FFF
        return ((word5 << 80) | (1 << 64) | 1).to_bytes(12, "big")
    sign = 1 if math.copysign(1.0, value) < 0 else 0
    a = abs(value)
    if math.isinf(a):
        word5 = (sign << 15) | (1 << 14) | 0x0FFF
        return (word5 << 80).to_bytes(12, "big")
    if k < 0:
        a = round(a, -k)
    elif k > 0:
        a = float("%.*e" % (k - 1, a))
    else:
        a = float(round(a))
    if a == 0.0:
        word5 = sign << 15
        return (word5 << 80).to_bytes(12, "big")
    # The power of ten, then the digits from 1.0 up to 9.99.
    exp = int(math.floor(math.log10(a)))
    scaled = a / (10.0 ** exp)
    # The logarithm was a hair too small.
    if scaled >= 10.0:
        exp += 1
        scaled /= 10.0
    digits = "%0.16f" % scaled
    digits = digits.replace(".", "")
    if len(digits) < 17:
        digits += "0" * (17 - len(digits))
    digits = digits[:17]
    se = 1 if exp < 0 else 0
    e = abs(exp)
    if e > 999:
        e = 999
    word5 = (sign << 15) | (se << 14) | \
        (((e // 100) & 0xF) << 8) | (((e // 10) % 10) << 4) | (e % 10)
    word4 = (int(digits[0]) & 0xF) << 12
    # Sixteen decimal digits read as hexadecimal are just what is needed: one
    # digit in each four bits.
    frac = int(digits[1:17], 16) & ((1 << 64) - 1)
    raw = (word5 << 80) | (word4 << 64) | frac
    return raw.to_bytes(12, "big")
