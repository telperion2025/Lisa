# 2026-12-11: 68000 trace and address errors; assembler and disassembler cross-checks

## Trace and address error in the Pascal core

`pascal/src/m68k.pas` had neither. Now:

- **Trace** (vector 9): when T is set as an instruction starts, a trace
  exception follows it, pushing the next PC and the SR with T. As in
  Musashi, an instruction that takes another exception is not traced, and
  a trace ends a STOP.
- **Address error** (vector 3): a word or long access at an odd address
  (data, stack, or the instruction fetch after a jump to an odd address)
  raises `EM68kAddressError`. `Run` catches it and stacks the 68000's
  group 0 frame: special status word (read/write and function code: 1/5
  data, 2/6 program, which includes PC-relative operands), access
  address, instruction register, SR and PC. It takes 50 cycles in place of
  the instruction's. An odd supervisor stack while stacking any exception
  frame halts the CPU (double fault).
- Details follow Musashi so the vectors compare exactly: MOVE sets its
  flags after the write, so a faulting MOVE leaves them; MOVE.L and
  MOVEM.L to -(An) write the low word first, so the fault address is 2
  bytes up; CLR faults as a write; UNLK, RTS and RTE move A7 before
  the faulting read.

`make cputest` builds Musashi with its trace and address-error emulation
on. The existing 420,000 vectors still pass, and a second generator
(`build/musashi_vectors_exc`) starts half its vectors traced and makes a
quarter of the address registers and some stack pointers odd: 100,000
random vectors plus 10,000 per instruction line, all matching. Skipped
as Musashi deviations: flags the manual calls undefined that end up in a
trace frame (BCD, divide overflow), and MOVE16, which Musashi runs on a
68000.

`pascal/tests/cpuexc.pas` (187 checks) covers interrupt levels 1-7
against every mask, with level 7 taken even at mask 7. It checks the
frame, the new mask, entry from user mode with T set, and waking from
STOP. It also covers PC-relative LEA, MOVE, BRA and JSR across the 16 MB
wrap and the instruction fetch at $FFFFFE, plus one hand-checked trace
frame and one address error frame.

No speed cost (cpubench about 31-35M instructions a second before and
after). `make lockstep` (3M steps), `make test`, all 30 TOSEC disks,
the Lisa 1 ROMs, install-office, the Office apps, daily use, the
Workshop install, MacWorks XL install and check, and check-models all
pass.

## Assembler and disassembler

`tests/test_m1_asm_crosscheck.py` collects every program the M1 KAT
files assemble (138 programs, about 620 instructions) and checks that
each disassembles to text that reassembles to the same bytes. It also
checks that Musashi's disassembler (`build/musashi_dasm`) reads each
instruction with the same mnemonic and length. Over the whole opcode
space, every word Musashi's 68040 decoder rejects is shown as `.word`,
except some 68020+ and 68851 forms whose operands are not checked, and
every instruction Musashi's 68000 decoder knows is decoded. Random input
never raises.

Bugs found and fixed:

- `disassemble_68k` decoded MOVEQ only for D0 and values 0-15; the rest
  came out as `.word`.
- It printed ADDQ/SUBQ #1 as the pseudo-ops INC/DEC, and could take a
  DBcc/Scc size field for one.
- It accepted effective addresses no 68000-family CPU allows (MOVEA.B,
  LEA (An)+, OR with An, ADDQ.B to An, writes to PC-relative or
  immediate operands, and so on: about 7,000 opcode words). An effective
  address check per instruction class now shows them as data.
- Reading past the end of the buffer raised IndexError; it now reads
  zeros.
- `asm_common.py` did not import `Literal`, so any `.word`/`DC` data
  directive raised NameError.

`tests/README.md` describes the KAT fixture format and the Musashi
vector checks.

## Still open in M1

Assembler model gating (step 206): `Asm68k()` with the default model
accepts the whole 68000 family on purpose, so 68010+ opcodes are only
rejected with an explicit model. MMU integration runs of the KAT suite
(248, 249) and the acceptance gates that depend on them are not done.
