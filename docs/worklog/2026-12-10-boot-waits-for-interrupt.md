# 2026-12-10 — The boot waits for an interrupt that never comes

After the CPU and MMU fixes (commit 917860b) the Workshop 3.0 boot no longer
stops at loader error 10730. The loader switches to user mode and the loaded
code runs. This entry records where it ends up. Found with the Pascal runner:

    build/lisarun --steps 100000000 --profile
    build/lisarun --steps 100000000 --trace-from 99999970
    build/lisarun --steps 100000000 --dump ADDR:LEN

## What it does

Before the loop, the loaded code makes 654 TRAP calls (TRAP #5 18 times,
#6 561, #7 75). Almost all of the 100M steps are then one 15-instruction
loop, run 6.5 million times:

    4C0270  TST.B   -1372(A5)      ; global flag ($CC3EAC, 0): set -> leave
    4C0276  MOVEA.L 10(A6),A0      ; handle to a record
    4C027A  MOVE.L  (A0),-(A7)     ; record at $CC5FCC
    4C027C  PEA     -42(A6)
    4C0280  JSR     2004(A5)       ; via $CC4BDC to $2E2BE4: local := record+20
    4C0284  CMPI.B  #2,-42(A6)     ; until the status byte is 2
    4C028A  BNE     4C0276

It polls the byte at $CC5FE0 (offset 20 of the record at $CC5FCC) until it
reads 2; it stays 0. The code runs in user mode with SR $0000, so all
interrupt levels are enabled.

## Why nothing changes it

The OS has installed interrupt handlers and enabled VIA interrupts:

- Autovectors: level 1 $5208A6, level 2 $520A50, levels 3-5 $4602E2/$4602F8/
  $46030E, level 6 $46032E, level 7 $2E29F6.
- VIA1 ($FCD901) IER $C0: Timer 1 enabled. VIA2 ($FCDD81) IER $82: CA1
  (the COPS data-ready line) enabled. Neither IFR has a bit set.

The emulator's VIAs have no timers and are not connected to the CPU's
interrupt lines, so no interrupt is ever taken (the profile shows none).
Which device is meant to complete this record (a timer tick, COPS or a disk
request faked by the 8800CE shim) is not yet known.

## Next

Model the 6522 timers and interrupt flags and wire the VIA IRQ outputs to the
68000 interrupt levels (levels from the hardware manual, [C] before use).
Then find which handler writes $CC5FE0 to see what this code waits for.
