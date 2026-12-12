# 2026-12-12: assembler/disassembler review, and the Python core's BCD, MOVEM and CMPM

This follows on from docs/worklog/2026-12-12-m1-mmu-verification.md. It
closes steps 216 and 217, the last two open in M1-CPU, and fixes the
Python core bugs that the vector replay still showed.

## Assembler and disassembler (216, 217)

Every opcode word from $0000 to $FFFF went through `disassemble_68k`,
with fixed extension words, and the text was reassembled with
`Asm68k("68000")`. 45,831 instructions came back as the same bytes. The
other 19,513 are `.word` rows or forms the 68000 model refuses (68010+,
68851, FPU). 404 failed, and all of them were one missing mode:
**d16(PC)**. The assembler had d8(PC,Xn) but not `18(PC)` or `(18,PC)`.
That is why the KAT for d16(PC) hand-encodes its bytes. It is now
accepted, with the displacement as written, as d8(PC,Xn) has it. The
check is `TestWholeOpcodeSpaceRoundTrip` in
tests/test_m1_asm_crosscheck.py (about a second).

## Python core

I ran a random differential of three-instruction snippets after a
preamble that loads random registers and CCR, comparing Python against
Musashi on registers, SR and PC. These bugs were left after PR 34:

- **ABCD/SBCD Dy,Dx** replaced the whole register with the byte result
  and set Z instead of only clearing it. An older decode block shadowed a
  second, closer implementation further down, which was dead code and
  is now removed. ABCD, SBCD and NBCD now use the Pascal core's
  arithmetic (`_bcd`, from `Bcd` in pascal/src/m68k.pas), which matches
  Musashi for invalid digits and V too.
- **ABCD/SBCD -(A7)** stepped A7 by 1. A7 steps by 2 on bytes.
- **MOVEM -(An)** with An in the list stored the decremented An. The
  68000 stores the value from before the instruction.
- **CMPM** read both operands before stepping either, so CMPM (An)+,(An)+
  compared a byte with itself. It also stepped A7 by 1 on bytes and never
  set V.

tests/test_m1_cpu_review.py has nine cases, each compared with Musashi.
Six fail on the code before this change, and the other three guard the
NEGX and MOVEM.W fixes from PR 34.

`scripts/pycpuvec.py build/vec_all.bin`, the same 20,000 vectors as the
earlier worklog, went from 12,157 matching to 12,248. What still differs
is exceptions the Python core doesn't model as a 68000 does (see
docs/m1-cpu-coverage.md), plus a few line 8/9/C memory-write and DIVS
flag cases still to look at.

The two Sony DC42 tests that read the TOSEC zip now skip with a message
when it hasn't been fetched, as the other image-dependent tests do.
