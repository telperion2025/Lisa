# Tests

`make test` runs everything (`make check` leaves out the tests that
need disk images): the Free Pascal unit tests under
`pascal/tests` (see the Makefile), then this directory with
`python3 -m pytest tests`.

## Known-answer tests (KATs)

The M1 CPU tests (`test_m1_kat*.py`, `test_m1_exceptions.py`,
`test_m1_cpu.py` and the other `test_m1_*` CPU files) are known-answer
tests for the Python 68000 core (`lisa_emu/core/cpu.py`). A fixture is a
short program written as a list of assembler lines:

```python
emu, mem, d0 = run([
    "MOVE.L #1, D0",
    "ADD.L #2, D0",
    "STOP #$2700",
])
self.assertEqual(d0, 3)
```

- `run` (each file has its own small helper) assembles the lines with
  `Asm68k` (`lisa_emu/tools/asm_m68k.py`) at an origin, by default
  `$1000`, into a zeroed `bytearray`, and runs it with `Emu68k` from
  that address.
- `STOP` ends the run when no interrupt source is attached: `Emu68k.run`
  returns D0, and the registers stay on the emulator (`emu.d`, `emu.a`,
  `emu.pc`, `emu.sr`). The test then checks D0, other registers, flags or
  bytes of `mem`.
- Labels end with a colon on a line of their own (`DONE:`); immediates
  use `#`, hex uses `$`. Exception tests put handler addresses in the
  vector table at the start of `mem` and assemble the handler at its own
  origin.
- Fixtures are for the 68000: `Asm68k()` with no model.

`test_m1_asm_crosscheck.py` collects every fixture the KAT files
assemble and checks the tools on them: each program disassembles
(`disassemble_68k`) back to text that reassembles to the same bytes, and
Musashi's disassembler (`build/musashi_dasm`, built by `make test`) reads
each instruction with the same mnemonic and length. It also checks the
whole opcode space: words no 68000-family CPU decodes come out as
`.word`, every 68000 instruction is decoded, and random input never
breaks the disassembler.

## Pascal core against Musashi

`make cputest` checks the Free Pascal 68000 (`pascal/src/m68k.pas`)
against Musashi (`third_party/musashi`), one random instruction at a
time. `pascal/tests/musashi_vectors.c` writes the vectors (format in its
header comment): random registers and SR, an instruction stream at a
random PC, and Musashi's resulting registers, memory writes and cycle
count. `pascal/tests/cpuvec.pas` runs each on the Pascal core and
compares. Musashi is built with its trace and address-error emulation on.
`build/musashi_vectors_exc` also starts half the vectors with the trace
bit set and makes some address registers and stack pointers odd.
Musashi's own deviations from the 68000 manual are counted as skipped,
with the reason in `cpuvec.pas`. `pascal/tests/cpuexc.pas` covers what
single random instructions cannot reach: interrupt levels against the
mask, and addressing that wraps at 16 MB.

## Fixtures on disk

- `fixtures/gcr_vectors.txt`: Sony GCR sectors encoded by
  `lisa_emu/io/gcr.py`, read by `test_m3_gcr.py` and by
  `pascal/tests/gcrtest.pas`.
- Disk images are not in git (`images/disks`, and the bitsavers mirror
  some scripts read). Python tests that need one skip when it is
  missing. `make gcrtest` and `make disktest` unpack the TOSEC set
  (`scripts/unpack-tosec.py`) first. `docs/checksums.md` lists the MD5s
  of the ROM and disk images.
