# Apple Lisa Emulator

A from-scratch emulator of the Apple Lisa line (Lisa 1, 1983, and Lisa 2 / Macintosh XL, 1984), running Lisa OS 3.1 and the Lisa Office System 7/7.

## Status

Spec phase; M1 (CPU core) underway. Design spec: [`docs/design-spec.md`](docs/design-spec.md)

## Repository layout

```
lisa_emu/                 Python package (reorganized from the SOPHIE BASIC 68k modules)
  defs.py                 shared 68k ISA/memory layer (exceptions, memory primitives,
                          MMU/FP constants, float conversions) used by core and tools
  core/cpu.py             Emu68k: the MC68000-family interpreter core, with a pluggable
                          MMU seam (_translate) where the Lisa MMU will slot in
  tools/asm_common.py     two-pass assembler driver (Assembler)
  tools/asm_m68k.py       Asm68k assembler backend (tables, encoders, model gating)
  tools/disasm.py         68000-family disassembler (disassemble_68k)
  machine.py              per-model configuration: Lisa 1, Lisa 2, Lisa 2/10,
                          Macintosh XL (Machine, get_model, LISA_MODELS)
tests/test_smoke.py       assemble -> execute -> disassemble round-trip tests
tests/test_machine.py    per-model configuration tests (Lisa 1 vs Lisa 2)
docs/design-spec.md       design spec (M0)
```

Run the tests: `python3 tests/test_smoke.py`

The core depends only on `lisa_emu.defs`; the tools depend on the core's shared
layer, never the reverse.  Layering: `defs` <- `core`, `tools`.

## House conventions

Follows the Pre-1990 Emulation Campaign doctrine: spec before code, Python first (Go/C fallback only if speed binds), from-scratch emulation (no wrappers), macOS/Linux targets, and [C]/[S]/[TBD] confidence marks in the spec.

## Software assets and licensing

- Lisa OS 3.1 source is public via the Computer History Museum (Apple Academic License Agreement, released January 2023). It is used as *documentation only* and is not redistributed in this repo.
- ROM and disk images committed here are for development and regression testing only, and are presumed abandonware; rights-holders who object can open an issue and the image will be removed promptly.
