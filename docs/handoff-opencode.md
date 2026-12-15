# Handoff Notes for the Successor LLM (OpenCode)

These notes are for the model that continues coding this emulator after the
spec/roadmap phase. Read this file, then `docs/design-spec.md`, then
`docs/roadmap-1024.md` before writing code.

## What exists (all on main, byte-verified)

- `docs/design-spec.md` — the design spec, milestones M0–M6.
- `docs/roadmap-1024.md` — the full roadmap: M0–M6 expanded into exactly
  1024 numbered, checkboxed steps. **Work them in order; tick the box when
  the step's tests pass and the commit is pushed.**
- `docs/research/hardware-notes.md`, `software-notes.md`,
  `resource-catalog.md`; `docs/manuals/` (provenance-marked extracts).
- `lisa_emu/` package: `defs.py` (shared ISA/memory layer),
  `core/cpu.py` (Emu68k interpreter with the `_translate` MMU seam),
  `tools/` (two-pass assembler + 68000-family disassembler),
  `machine.py` (Lisa 1 / Lisa 2 / Lisa 2-10 / Mac XL configs).
- `tests/test_smoke.py` (7 tests) + `tests/test_machine.py` (9 tests).
  All 16 must stay green: `python3 tests/test_smoke.py` and
  `python3 tests/test_machine.py` from the repo root.
- `scripts/make_roadmap_1024.py` — the roadmap generator.

## House doctrine (non-negotiable)

1. **Spec before code.** No milestone work starts before its spec section
   and roadmap steps exist.
2. **Free Pascal.** The emulator is being ported to Free Pascal for speed
   (Python measured at one fifth of a real Lisa). The Python version stays
   as the reference until the port matches it. See `docs/pascal-port-spec.md`.
3. **Other emulators are references.** LisaEm, MAME and Musashi may be read,
   run and compared against (local clones in `~/mirrors/emulators/`). Goal:
   be better than them, so treat what they do as a lead to verify, not as
   truth. Rules:
   - No wrappers: the emulator never links or calls them at run time.
   - Behaviour learned only from another emulator is [S], cited as
     `[S, LisaEm src/lisa/io_board/cops.c]` (or the MAME/Musashi file).
     It becomes [C] only with Apple documentation, the OS/ROM source, a
     ROM disassembly or real hardware.
   - Code: MAME's Lisa driver (BSD-3-Clause) and Musashi (MIT-style) may be
     adapted, with the original copyright notice kept in the file header.
     This project is MIT-licensed. LisaEm is GPL v3, so never copy or
     translate LisaEm code; read it for behaviour only.
   - Record every use in `ACKNOWLEDGEMENTS.md`. This is not a clean-room
     project.
4. **Confidence marks.** Facts about the real machine carry [C] (confirmed),
   [S] (suspected), or [TBD] in docs. Never silently upgrade a [TBD].
5. **Commit early, commit often.** Each roadmap step ≈ one meaningful commit.
   Push after every green suite, and byte-verify pushes (fetch back and
   compare).

## Architecture rules

- Layering is strictly `defs` <- `core` <- `tools`. The core never
  imports tools; tools may import core/defs.
- The Lisa MMU plugs into the core's existing `_translate` seam — do not
  scatter translation through the interpreter.
- Peripheral bus regions in `machine.py` deliberately raise until M2+.
  Fill them in milestone order, not ahead of need.
- Tests are known-answer: assemble with the in-repo assembler, execute on
  the core, assert state; the disassembler powers traces. Do not introduce
  external 68k test frameworks without noting why.

## Facts that matter (from M0 research)

- Lisa MMU: 128 segments; A17–A23 select the segment; SORG/SLIM registers
  hold origin/limit. Exact register encodings are still [TBD] — verify
  against the RM248 boot ROM listing and the CHM Lisa OS 3.1 source before
  implementing (M0-closure steps).
- Video: 720×364, ROM-set video page/latch. I/O board: 6504 CPU + 6522 VIA
  + Z8530 SCC. Clock-driven 5 MHz scheduler from the start; Sony floppy
  before Twiggy.
- Open questions Q1–Q8 live in `docs/research/hardware-notes.md`. Close
  them with evidence, and record the source, before relying on the answer.

## Environment and assets

- ROM/disk binaries and reference documents may be fetched via
  `scripts/fetch-resources.sh` where network access allows. **Never commit ROM or disk
  binaries as text, and never fabricate "expected" behavior you could not
  verify against a real image or a primary document.**
- Lisa OS 3.1 source (CHM release, Jan 2023): distributed under the Apple Academic
  License, which forbids redistribution, so it is **not** committed. Download it from
  the Computer History Museum (https://info.computerhistory.org/apple-lisa-code), unpack it to `images/source/Lisa_Source/` (ignored by
  git) and read it as reference documentation only; never copy it into the repo.

## Roadmap maintenance

- `docs/roadmap-1024.md` is **generated**. To change it, edit
  `scripts/make_roadmap_1024.py` and regenerate; the script asserts exactly
  1024 steps. Do not hand-edit the markdown, and never let the count drift
  from 1024.
- If a step turns out wrong, replace it with a corrected step (and note why
  in the commit message) rather than deleting it and shrinking the count.
