# M1 coverage: the 68000 core and the Lisa MMU

What checks the CPU and MMU, and what is known not to be modelled
(2026-12-12). The shipping core is the Free Pascal one
(`pascal/src/m68k.pas`, `pascal/src/lisammu.pas`); the Python core
(`lisa_emu/core/cpu.py`, `lisa_emu/lisa_mmu.py`) is the reference model the
KAT fixtures and tools run on. `make test` runs everything below except the
Python vector replay and the benchmarks.

## Pascal 68000 core (`make cputest`)

| Check | What it covers | Result |
|---|---|---|
| `build/cpuvec build/vec_all.bin` | 100,000 random single instructions over the whole opcode space, random registers, SR and PC, against Musashi (registers, SR, PC, every byte written, clock cycles) | 0 failed, 106 skipped as Musashi deviations |
| `build/cpuvec build/vec_exc.bin` | 100,000 more with half started traced and a quarter of address registers and stack pointers odd (trace and address-error exceptions) | 0 failed, 499 skipped |
| per line 0-F | 20,000 vectors per opcode line, plus 10,000 traced/odd per line | 0 failed |
| `build/cpuexc` | interrupt levels 1-7 against every mask, exception frames, STOP wake-up, PC-relative fetches across the 16 MB wrap | 187 checks pass |
| `build/cpubench` | instructions per second on a flat bus | see docs/worklog/2026-12-10-speed-baseline.md |

The skipped vectors are the documented places where Musashi itself differs
from a 68000 (`pascal/tests/cpuvec.pas`).

## Python reference core (`pytest tests`)

| Check | What it covers |
|---|---|
| `tests/test_m1_kat*.py`, `test_m1_cpu.py` | the known-answer fixtures, all instruction groups (tests/README.md) |
| `tests/test_m1_exceptions.py` | divide by zero, CHK, TRAPV, privilege violation, trace, autovectors, SR transitions, frames, USP/SSP, reset |
| `tests/test_m1_differential_musashi.py` | short programs against the Musashi harness (`third_party/musashi/build_harness.sh`) |
| `tests/test_m1_asm_crosscheck.py` | every KAT fixture assembled, disassembled and read the same by Musashi's disassembler; the whole opcode space against Musashi's 68000 and 68040 decoders |
| `tests/test_m1_asm_crosscheck.py` `TestWholeOpcodeSpaceRoundTrip` | every opcode word the disassembler decodes and the 68000 assembler accepts (45,831) reassembles to the same bytes |
| `tests/test_m1_cpu_review.py` | BCD (register and -(An) forms, invalid digits, sticky Z), NEGX, MOVEM and CMPM cases, each against Musashi |
| `tests/test_m1_asm_model_gate.py` | 68010+ forms rejected by a strict 68000 assembler |
| `scripts/pycpuvec.py build/vec_all.bin` | the same Musashi vectors as cpuvec, replayed through the Python core (not in `make test`; about 4 ms a vector) |

What the Python core does not model, from the vector replay
(docs/worklog/2026-12-12-m1-mmu-verification.md has the counts): address
error exceptions; the illegal-instruction exception for opcodes the 68000
lacks (the core is a 68000-family core and decodes 68020+ forms or raises
`AsmError`); line A/F frames. BCD now follows the Pascal core's (and
Musashi's) arithmetic, invalid digits and V included. The
Pascal core models all of these and is what runs the Lisa.

## MMU

| Check | What it covers |
|---|---|
| `tests/test_m1_mmu*.py` | SORG/SLIM, limits, stack segments, contexts, setup decode, I/O and special space, the ROM's own MMU programming |
| `tests/test_m1_mmu_kat.py` | all 128 segments map; segments 1-127 fault |
| `tests/test_m1_mmu_access.py` | SLIM access control ($4/$5 read only, $6/$7 read/write, $8/$9 I/O, $F special, anything else invalid), supervisor-only segments, segment 0 map and fault, and the encodings RM248.B/G/M/S and the Lisa OS loader (DO_AN_MMU, INITMMUTIL, BOOTINIT) rely on |
| `tests/test_m1_kat_through_mmu.py` | the 130 CPU KAT tests flat, through identity maps and through scrambled maps |
| `build/mmutest` | the Pascal MMU against the same access-control cases (30 checks); `--bench` times a lookup |

The software checks (Office System, Workshop, MacWorks, Xenix, the model
checks) run the whole machine through this MMU on every release.

## Open

- Step 233 (map RAM in main memory): the Lisa keeps its maps in the MMU's
  own registers, which are modelled; the copy in main memory is the OS's
  segment map table, software. See the worklog.
- Step 250 needs LisaEm built as a differential runner (step 13).
