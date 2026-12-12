# M1 CPU coverage

What checks the two 68000 cores, as of 2026-12-12. The Free Pascal core
(`pascal/src/m68k.pas`) is the one `lisarun` runs. The Python core
(`lisa_emu/core/cpu.py`, `Emu68k`) is the reference model the
known-answer tests and the boot traces were built on. Musashi
(`third_party/musashi`) is the independent oracle for both.

## Pascal core (`make cputest`)

| Check | What it covers | Result |
|---|---|---|
| Random vectors, whole opcode space | 100,000 single instructions with random registers, SR and extension words, compared with Musashi on registers, SR, PC, every byte written and the clock cycles | 0 failures |
| Random vectors, per instruction line | 20,000 per line 0-F (320,000) | 0 failures |
| Trace and address error | 100,000 vectors plus 10,000 per line started with T set and odd address registers and stack pointers | 0 failures |
| `cpuexc` | interrupt levels 1-7 against every mask, exception frames, STOP wake-up, PC-relative LEA/MOVE/BRA/JSR, the fetch across the 16 MB wrap | 187 checks pass |
| Cycle counts | the per-opcode cycle table (`pascal/src/cycles68k.inc`) against Musashi in every vector above | 0 mismatches |
| Speed | `make bench`: 46.8 million instructions a second on the benchmark mix; a real Lisa runs about 400,000-500,000 (docs/worklog/2026-12-10-speed-baseline.md) | about 100x headroom |

The vectors that are skipped are the few where Musashi itself is known
to differ from a real 68000 (`musashi_vectors.c` lists them).

## Python core (`python3 -m pytest tests`)

| Tests | What they cover |
|---|---|
| `test_m1_kat*.py` (12 files) | known answers for every instruction family, the MOVE.W source x destination EA matrix, condition codes, shifts and rotates, BCD, MOVEM, bit operations, multiply and divide |
| `test_m1_exceptions.py`, `test_m1_aline.py` | illegal instruction, divide by zero, CHK, TRAPV, privilege violation, the A-line trap, stack frames, USP/SSP switching |
| `test_m1_a7_byte_predec_postinc.py`, `test_m1_addq_*.py` | A7 byte steps of 2, ADDQ/SUBQ to address registers |
| `test_m1_differential_musashi.py` | short programs run on both cores, compared on every register |
| `test_m1_cpu_review.py` | the nine cases the 2026-12-12 review found (BCD, NEGX, MOVEM, CMPM), each compared with Musashi |
| `test_m1_kat_through_mmu.py` | the 130 KAT programs run flat, through an identity MMU and through scrambled maps, byte for byte the same |
| `test_m1_mmu*.py`, `test_m1_memsize.py` | the Lisa MMU: SORG/SLIM, contexts, faults, the boot ROM's memory sizing |

## Assembler and disassembler

| Test | What it covers |
|---|---|
| `test_m1_asm_crosscheck.py` | every KAT program round-trips through the disassembler; Musashi's disassembler reads each instruction the same; the whole opcode space against Musashi's 68000 and 68040 decoders; random words never crash it; every 68000 opcode word (45,831 of them) disassembles to text that reassembles to the same bytes |
| `test_m1_asm_model_gate.py` | 32 newer forms refused on a 68000 and accepted from the model that added them |
| `test_m1_disasm.py` | readable output for moves, ALU, control flow, addressing modes, shifts, multiply and divide |

## Still open in M1

These are all MMU work, with none left on the CPU:

- the map RAM model (step 233),
- encoding checks against the RM248 B, G, M and S boot ROM sources and
  the Lisa OS MMU setup (235-241),
- a supervisor-only segment test (245),
- the LisaEm differential (250, which needs LisaEm built, M0 step 13),
- closing hardware-notes Q1 (252), the MMU lookup benchmark (253) and the
  segment 0 sweep (255).
