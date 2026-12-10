# 2026-12-10: CPU speed baseline

Measured: ROM H from reset, Lisa 2 machine with MMU, no trace callback,
1,000,000 instructions in 11.8 s = **about 85,000 instructions per second**
(Python 3.14.8, this Mac).

A real Lisa's 68000 runs at 5 MHz. At a typical 10-12 clocks per
instruction that is roughly 400,000-500,000 instructions per second [S],
so this core runs at about **one fifth of real speed**. LisaEm and MAME
both run faster than a real Lisa.

House rule 2 (Python first, Go/C only if speed provably binds) is now
met: speed binds. Lisa OS cannot be usable below real speed.
