# Free Pascal port: spec

Decided 2026-12-10 by the project owner: the emulator moves to Free Pascal
for speed (the Python core runs at about 85,000 instructions per second,
roughly one fifth of a real Lisa; see
`docs/worklog/2026-12-10-speed-baseline.md`). Pascal is also the Lisa's own
language. The Python implementation stays in the repository as the
reference until the Pascal version matches it.

## Toolchain

- Free Pascal 3.2.2 (`fpc`), `{$mode objfpc}`, no Lazarus, no packages
  beyond the RTL (SysUtils, Classes).
- Targets: macOS (x86_64 and arm64) and Linux.
- Build: `make` at the repo root, output in `build/` (ignored by git).
  Release flags `-O3 -CX -XX`; debug flags `-g -Cr -Co -Ct -gl`.

## Layout

```
pascal/
  src/
    m68k.pas        68000 core (TM68000): registers, decode, exceptions
    lisammu.pas     Lisa MMU: 4 contexts x 128 segments, setup mode
    lisabus.pas     physical bus: RAM (populated size), boot ROM, I/O dispatch,
                    MMU control ports; implements the core's bus interface
    via6522.pas     6522 VIA
    lisaio.pas      I/O space decode (VIAs, placeholders) as in core/via.py
    sonydisk.pas    DC42 floppy image reader
    floppyctl.pas   floppy controller (6504) at its shared-RAM interface
    cops.pas        keyboard/mouse/clock COPS at the keyboard VIA's port A
    profile.pas     ProFile hard disk on the parallel VIA
    scc.pas         Z8530 serial controller (the ROM's register test and
                    loopback)
    inputscript.pas scripted keyboard, mouse, disk swaps and screen saves
    osmouse.pas     where the OS (or boot ROM) keeps the cursor location
    display.pas     the live window: screen, keyboard, mouse, sound (SDL2)
    sdl2lib.pas     SDL2 bindings, loaded at run time (dynlibs) only for
                    --window, so headless builds and runs need no SDL2
    machine.pas     TLisaMachine: models, RAM size, ROM loading, reset
    bringup.pas     bring-up hooks (PC hooks) ported from machine.py and the
                    trace tools, each marked [TBD] as in Python
  lisarun.pas       command-line runner: boot ROM + disk, step limit, trace
  tests/
    musashi_vectors.c  random single-instruction test vectors, with
                    Musashi's results
    cpuvec.pas      runs those vectors through TM68000 and compares
    cpubench.pas    CPU speed on a flat RAM bus
    fdctest.pas     floppy controller commands against a test image
    profiletest.pas ProFile handshake, read, write and status block
    unit tests      MMU, bus, VIA (plain assert programs)
Makefile            make / make cputest / make bench / make test
```

The 68020-68060, FPU and 68851/030/040 MMU code in the Python core is not
ported: the Lisa has a 68000.

## Correctness strategy

Two oracles, used for different things:

1. **CPU: Musashi.** The Pascal 68000 core aims to be correct per the
   Motorola M68000 Programmer's Reference Manual, not to copy the Python
   core. Random single-instruction vectors (all opcodes, random registers
   and SR, deterministic pseudo-random memory) run through Musashi and
   TM68000; registers, SR (defined flags only) and the final value of every
   written byte must match. Flags the manual calls undefined are masked.
2. **Machine: Python.** `lisarun --trace` and a Python tracer emit the same
   per-instruction trace (step, PC, opcode, D0-D7, A0-A7, SR, MMU context
   and setup bit). A comparator reports the first divergence. When they
   differ, Musashi decides whether the CPU is at fault; if Python is wrong,
   Python is fixed (it remains the reference while the port runs).

Known Python core bugs found while writing this spec (to be fixed in Python
and covered by tests, so the reference stays honest):

- Exceptions set the S bit before pushing SR, so the pushed SR has S set;
  there is no separate user and supervisor stack (USP/SSP swap).
- DIVS treats the dividend as unsigned; DIVU checks overflow as signed.
- ROL/ROR modify the X flag; a register shift by a count of 0 leaves
  the flags unchanged (C must clear, N/Z set).
- No address error on odd word/long accesses (Musashi's harness has address
  errors off too; enable in both later).
- Bus error stack frame not built (TODO in cpu.py).

## Trace format

Text, one line per instruction, before it executes:

```
<step> <pc:06x> <op:04x> <d0>..<d7> <a0>..<a7> <sr:04x> <ctx> <setup>
```

Registers as 8 hex digits. Step counts from 1.

## Status

- 2026-12-10: `m68k.pas` done. 500,000 random vectors (all opcodes, plus
  20,000 per instruction line) match Musashi with no failures; skipped
  cases are Musashi's own deviations (MOVE16 accepted in 68000 mode, DIVS
  $80000000/-1, flags on divide by zero). 35.5M instructions/s on a flat
  RAM bus (Python: 85,000).
- 2026-12-10: `lisammu`, `lisabus`, `lisaio`, `sonydisk`, `machine`,
  `bringup` and `lisarun` ported. `make lockstep` runs the Python and Pascal
  boots side by side through pipes: the first 8,000,000 steps match
  register for register. Getting there exposed Python CPU bugs (fixed in
  Python, as this spec planned): CLR left Z clear; ADD, SUB, ADDQ and SUBQ
  did not set X; ROL/ROR changed X; zero-count shifts left the flags;
  memory shifts decoded type and direction from the wrong bits; MOVEA set
  flags; DBcc cleared the high word; EXT.W extended into the high word;
  ORI/ANDI/SUBI/ADDI/EORI/CMPI read the EA before the immediate; there was
  one stack pointer; exceptions pushed an SR with S already set; RTE popped
  the PC after switching stacks. Both MMUs also had the stack-segment limit
  inverted (see hardware-notes). With these fixed, the boot no longer stops
  at loader error 10730: the Workshop loader switches to user mode and runs
  on (100M steps in 7.8 s in Pascal, about 13M steps/s with MMU and I/O).
  The bus-error frame still differs (Python stacks 6 bytes, Pascal the
  68000's 14); no bus error occurs in the first 8M steps.

- 2026-12-10: VIA timers and interrupts, vertical retrace and the status
  register added to both sides; `lisarun --watch` added. Lockstep still
  matches for 8M steps (566 interrupts). See
  `docs/worklog/2026-12-10-boot-waits-for-interrupt.md`.

- 2026-12-10: floppy controller (`floppyctl.pas`) modelled at its
  shared-RAM command interface, from the controller ROM's source. The boot
  ROM and the Workshop loader now read the disk through it, so the floppy
  bring-up stubs are no longer installed (they stay for `--no-fdc`, which
  lockstep uses, since Python has no controller). The Workshop 3.0 boot
  passes the old wait, reads 376 sectors, writes 33, and the OS runs until
  it shuts down and resets the machine at about 9.5M steps. See
  `docs/worklog/2026-12-10-floppy-controller.md`.

- 2026-12-10: invalid MMU segments now bus-error (the bring-up
  pass-through stays for `--no-fdc`), and the bus error frame for a fault
  at a jump target matches what the OS's handler expects. The OS loads the
  shell's code segments on those faults, and the Workshop 3.0 boot reaches
  the installer dialog by 15M steps. See
  `docs/worklog/2026-12-10-shell-code-faults.md`.

- 2026-12-10: the COPS (keyboard, mouse, clock) and a 5 MB ProFile on the
  parallel port. With scripted clicks and disk swaps the Workshop 3.0
  installer initializes the ProFile and installs onto it (6 diskettes,
  about 1G steps); booting from the ProFile reaches the Workshop command
  line, and typed keys run the File Manager. `scripts/install-workshop.sh`
  does both. See `docs/worklog/2026-12-10-profile-hard-disk.md`.

- 2026-12-10: the boot ROM's self-tests pass without the boot-forcing hooks
  (I/O wait states, the serial number PROM, parity and NMI, a Z8530), and
  the ROM starts up from the ProFile on its own. The COPS clock runs from
  the host's time. See `docs/worklog/2026-12-10-rom-self-tests-clock.md`.

- 2026-12-10: the Lisa Office System 3.0 installs onto the ProFile from
  its five diskettes, and the ROM starts it up to the desktop with no
  shortcuts. No emulator code changed. `scripts/install-office.sh` does
  both. See `docs/worklog/2026-12-10-office-system.md`.

- 2026-12-10: LisaWrite, LisaCalc, LisaDraw, LisaGraph, LisaList,
  LisaTerminal and LisaProject install onto the Office System ProFile and
  open new documents. Fixed the PC pushed for a bus error in a TST (the
  OS's stack-growth probe), and the COPS power-off command now ends the
  run. `scripts/install-office-apps.sh` does the install. See
  `docs/worklog/2026-12-10-office-apps.md`.

- 2026-12-10: 68000 cycle counts (they match Musashi on every test
  vector), `--speed turbo|lisa|cycles` (turbo stays the default; lisa
  runs at a real Lisa's speed), the speaker recorded with `--sound`, and
  the COPS reset line, which removes the boot ROM's keyboard error tones.
  See `docs/worklog/2026-12-10-timing-sound.md`.

## Order of work

1. Build skeleton, Musashi vector generator, TM68000 passing vectors.
2. Lisa MMU and bus, with the unit tests ported from tests/test_m1_mmu*.
3. VIAs and I/O placeholders, DC42 reader, bring-up hooks.
4. `lisarun` boots ROM H; trace matches Python to the floppy error point.
5. Speed check: at least 10x a real Lisa (about 5M instructions/s).
6. Python retired from the runtime path; new work (floppy controller) in
   Pascal.
