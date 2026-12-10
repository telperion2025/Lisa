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
2. **Python first.** Go/C fallback only if speed provably binds, and only
   after profiling.
3. **Own code, no copying.** No LisaEm/MAME wrappers and no code copied from
   other emulators. Use them as differential references (compare behavior).
   This is not a clean-room project: other emulators' source has been
   consulted, and every such reference is recorded in `ACKNOWLEDGEMENTS.md`.
   Add any new reference to another emulator's work there.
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
- Lisa OS 3.1 source (CHM release, Jan 2023): project owner has directed that this
  source is public domain and may be committed to the repo. Store under
  `images/source/lisa-source/` and use it as implementation/reference documentation.
  (Original CHM distribution noted Apple Academic License; follow owner direction.)

## Roadmap maintenance

- `docs/roadmap-1024.md` is **generated**. To change it, edit
  `scripts/make_roadmap_1024.py` and regenerate; the script asserts exactly
  1024 steps. Do not hand-edit the markdown, and never let the count drift
  from 1024.
- If a step turns out wrong, replace it with a corrected step (and note why
  in the commit message) rather than deleting it and shrinking the count.
