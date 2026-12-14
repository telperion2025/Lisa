# Apple Lisa Emulator — Design Spec

House conventions: Pre-1990 Emulation Campaign doctrine — spec before code, Python first (Go/C fallback only if speed binds), own emulation code (no wrappers), macOS/Linux targets, [C]/[S]/[TBD] confidence marks ([C] confirmed, [S] strong secondary evidence, [TBD] to verify before coding).

## 1. Scope and framing

- **Target platform:** the real Apple Lisa line — Lisa 1 (1983, Twiggy floppy) and Lisa 2 / Macintosh XL (1984, Sony 3.5" floppy), running Lisa Office System 7/7 and Lisa OS 3.1. [C]
- **This is straight emulation**, not an alternate-history machine. It is distinct from the Banana project (the fictitious 88k Lisa, which shares Lisa peripherals and the load-time translation idea but not this spec's goals). The two projects can share peripheral research; they do not share a repo.
- Feeds the Pre-1990 Emulation Campaign (wave: personal workstations/micros).
- Deliverable: an emulator with its own code, no wrappers around LisaEm or MAME. Not a clean-room implementation: other emulators' source has been consulted (see `ACKNOWLEDGEMENTS.md`).

## 2. Available software assets (the big advantage)

This machine is unusually well-sourced, which drives several design decisions:

- **Lisa OS 3.1 source code is public.** The Computer History Museum released it (announced 2018, released January 2023 for the Lisa's 40th) under the Apple Academic License Agreement. [C] The source of the OS **and** the seven applications (LisaWrite, LisaCalc, LisaDraw, LisaGraph, LisaProject, LisaList, LisaTerminal) was recovered. [C]
- Consequences for the emulator:
  - **Hardware registers can be verified against the OS source** instead of guesswork: the boot sequence, the MMU setup, I/O board handshakes, and disk driver code document the real hardware contract. This is a level of documentation almost no other pre-1990 platform has.
  - **Boot can be debugged at source level**: when the emulator wedges, disassemble the running PC, match against the Pascal source, and see exactly which device access is unemulated.
  - **License note:** the Apple Academic License is a source-reading license, not a redistribution licence. Plan: read the source as documentation in-repo via extracted notes ("hw-behaviour.md" style), do not commit the CHM source itself; ROM/disk images follow the campaign's 2026-11-28 abandonware policy (commit for development testing, remove on request). [C]
- **ROM images** (boot ROM, I/O ROM, etc.) and **disk images** are obtainable and treated as presumptive abandonware under house policy. [C]
- **Existing emulators as differential runners, not dependencies:** LisaEm is the obvious test-bed for A/B comparison, the same doctrine as using PCSX2 as a differential runner in the PS2 discussion. [S]

## 3. Machine model

Per-model configuration, selected at startup:

| Subsystem | Lisa 1 | Lisa 2 / Mac XL | Confidence |
|---|---|---|---|
| CPU | MC68000 @ 5 MHz | same | [C] |
| RAM | 512 KB – 2 MB | same | [C] |
| MMU | custom Lisa MMU (segment-mapped) | same | [C] |
| Video | 720×364, 1 bpp, own frame buffer organization | same | [S] |
| Floppy | 2× Twiggy (871 KB) | 1× Sony 3.5" (400 KB, double-density, GCR) | [C] |
| Hard disk | external Profile (5 MB, parallel) | internal Widget (10 MB, in 2/10) | [C] |
| I/O | CPU board + separate I/O board with its own 6504 CPU, VIAs, Z8530 SCC serial | same | [S] |

Details to pin down during the resource phase (each gets its own spec note before implementation):

- **Lisa MMU**: segment-based logical-to-physical mapping, distinct from the 68851/68030-style paged MMUs. The maps live in the MMU's own register RAM (4 contexts x 128 SORG/SLIM pairs); the OS keeps its master copy, the segment map table, in main memory and copies entries in with DO_AN_MMU. Verified against RM248 (all six source files) and the OS loader's MMU setup, 2026-12-12 (docs/worklog/2026-12-12-m1-mmu-verification.md). [C]
- **Video memory layout**: scanline packing/padding and the refresh timing that produces the Lisa's distinctive tall pixels. [S]
- **Twiggy vs Sony timing sensitivity**: the known hard part of Lisa emulation (also flagged in the Banana discussion). [S]
- **I/O board protocol**: 6504 firmware handshakes, keyboard/mouse handling (COPS-style controller), parallel port, dual serial via SCC. [S]
- **Widget/Profile command sets**: sector-level emulation, image format TBD. [TBD]

## 4. Code reuse from the SOPHIE BASIC project

The attached SOPHIE modules are directly reusable, which shortens the CPU-core phase dramatically:

- **`m68k.py`** — `Emu68k`: a working 68000-family interpreter with big-endian memory, supervisor/user modes, exception vectors, and a pluggable translation layer (`_translate`) with an ATC/MMU abstraction. Reuse plan:
  - Run it in `model="68000"` mode with a **new Lisa MMU** substituted behind the existing `_translate`/`_pread`/`_pwrite` seams — the MMU code paths for 68851/030/040 stay unused. [C]
  - Its 68881-style copro paths are irrelevant to the Lisa (no FPU); gate them off. [C]
  - In 68000 mode the brief extension word ignores bits 10-8 (no scale, no full format), SR keeps only T, S, I2-I0 and the CCR (fixed 2026-12-12 after replaying the Musashi vectors). [C]
- **`common.py`** — the two-pass assembler driver: reusable as-is for building test fixtures and known-answer tests in 68k assembly. [C]
- **`disasm.py`** — `_dis68k`: practical 68k disassembler for the debugging console (dump PC, trace boot). [C]
- Caution: these are **tooling and test assets**, not the shipped emulator core. The Lisa emulator gets its own `cpu.py` (derived from Emu68k) inside the new repo, so SOPHIE keeps a clean boundary. Model-gate behaviour (strict per-model opcode rejection) is carried over: any named model, 68000 included, is strict (tests/test_m1_asm_model_gate.py). [C]

## 5. Emulator architecture (Python-first)

```
lisa_emu/
  cpu.py          # 68000 interpreter (derived from Emu68k), Lisa MMU hooks
  lisa_mmu.py     # segment-mapped Lisa MMU, map RAM, traps on map faults
  video.py        # 720x364 frame buffer -> host window, scanline timing
  io_board.py     # 6504 CPU + I/O ROM, VIA(s), SCC (2x serial), parallel port
  floppy.py       # twiggy.py / sony.py backends, GCR sector level
  harddisk.py     # profile.py / widget.py command sets
  keyboard.py     # mouse + keyboard, Lisa keypad/macros
  scheduler.py    # 5 MHz master clock, video refresh, disk bit timing
  machine.py      # model config (Lisa 1 / Lisa 2 / Mac XL), reset & boot
  debug.py        # trace console wrapping _dis68k, breakpoints, mem dump
  images/         # ROMs and disk images (dev use, house policy)
tests/            # per-subsystem + known-answer tests via the assembler
```

Design decisions:

- **Clock-driven scheduler**: a single master cycle counter at 5 MHz drives the 68k, the 6504, video refresh, and disk bit streams. Timing-sensitive parts (Twiggy/Sony) get cycle budgets from the start, not patched in later. [S]
- **Display**: SDL/scaled window via a thin renderer; frame buffer read at emulation time (no host shortcuts inside memory access).
- **Debugger-first**: the trace console and disassembler land in milestone 0, because the Lisa OS source makes source-level debugging the main validation technique.
- **Speed fallback ladder** per campaign doctrine: pure Python → Numba/Cython on the 68k decode loop → Go port only if a 5 MHz 68000 plus timing fidelity cannot hit real-time in Python. A 5 MHz 68000 with cycle-approximate (not cycle-exact) timing is expected to be comfortable in Python. [S]

## 6. Validation strategy

1. **Unit level:** known-answer tests written with the SOPHIE assembler against the CPU core; MMU map/fault tests derived from the OS source's setup routines.
2. **Device level:** each peripheral booted standalone with small harness images (e.g. ROM stub writing to video RAM; I/O board echo test).
3. **Boot ladder:** ROM POST → boot block load → Lisa OS kernel start → Workshop prompt → Lisa Office System desktop → each of the 7/7 apps launches.
4. **Differential:** run the same ROM/disk steps in LisaEm and compare traces where timings are not cycle-critical; treat divergences as findings on both sides. [S]
5. **Acceptance:** a full Lisa Office System session — boot, create a LisaWrite document, save to Profile image, reboot, reopen — recorded as a regression script.

## 7. Milestones

- **M0 — Resource and verification phase.** Obtain Lisa OS 3.1 source, ROMs, disk images; write hardware notes from the OS source; pin down every [S]/[TBD] in section 3 to [C]. Output: `docs/hardware-notes.md`.
- **M1 — CPU + MMU.** 68k core passing the assembler-driven test suite; Lisa MMU implemented from OS-source ground truth.
- **M2 — Frame zero.** ROM POST running, video RAM visible on host display.
- **M3 — Boot block.** Sony-floppy path first (simpler media), boot Lisa OS 3.1 to the Workshop.
- **M4 — Office System.** Profile/Widget image, full 7/7 desktop.
- **M5 — Lisa 1 and Twiggy.** The hard floppy work, done last with everything else stable.
- **M6 — Polish.** Mac XL mode, headless/regression mode, packaging, README/NOTICE per house ROM policy.
- **M7 — Lisa 2 family.** `--model lisa1|2/5|2/10|macxl`, memory sizes, the Widget and the parallel-port card.
- **M8 — Everyday use.** Settings file, disk swapping in lisarun's window, real-world testing.
- **M9 — Unix.** Microsoft Xenix, and Carthage: our own BSD-style Unix for the Lisa, written entirely in Pascal (docs/carthage.md).
- **M10 — Releases.** The Mac app, then Linux, Windows and BSD builds and releases.

### Milestone checklist (2026-12-14)

- [x] **M0**: the OS source, ROMs and disk images are in hand and checksummed (docs/checksums.md); hardware notes written from the OS source and the boot ROM listing, with the open questions Q1-Q8 closed or reassigned (docs/research/hardware-notes.md section 10) and the OS boot unit's hardware touches mapped (section 7a). LisaEm and granny-smith are built as differential runners (scripts/lisaem-compare.sh, scripts/check-granny-smith.sh; docs/worklog/2026-12-14-sixty-loose-ends.md).
- [x] **M1**: the 68000 core passes the known-answer suite and 260,000 Musashi vectors with cycle counts; the Lisa MMU follows the boot ROM and OS sources (docs/m1-cpu-coverage.md). The map RAM is the MMU's own register RAM (step 233 reworded). The MMU context and PC of every instruction agree with LisaEm's through ProFile and floppy start-ups (lisaem-diff.py --mmu-context).
- [x] **M2**: ROM H's power-on self-test runs unforced to its start-up menu, shown live in the window (lisarun --window); the boot ROM's own checksum and chip sizes are checked at load, the I/O ROM is loaded and checked; lisarun --debug steps, runs and stops the machine with breakpoints.
- [x] **M3**: the Sony 400K and 800K floppy paths boot the Workshop and the Office System installer; all 30 TOSEC diskettes go through ROM H.
- [x] **M4**: the ProFile and the Widget hold the Office System 3.0 with all seven applications; the 7/7 desktop opens, saves and prints.
- [x] **M5**: the Lisa 1's two Twiggy drives boot Office System 1.0 on ROMs H, B and F and install it to the ProFile.
- [x] **M6**: MacWorks XL and the Mac XL's square-dot screen; headless runs with scripted input; the acceptance session is a regression test. Golden sessions compare screens; the machine's state saves and loads. Open: the release tag and announcement, and a Raspberry Pi run.

Step-by-step progress is in `docs/roadmap-1024.md`.

## 8. Risks and open questions

- Twiggy/Sony bit-level timing is the highest-risk subsystem (flagged in the Banana discussion too) — mitigated by doing Sony before Twiggy and by the OS source's driver code. Closed (2026-12-14): the 6504 hides the bits from the 68000, so lisarun moves whole sectors; `--floppy-timing drive` gives each command the drive's time from the I/O ROM's own parameters (hardware-notes section 6a). The Twiggy's rotation speeds are from MAME. [C for the Sony, S for the Twiggy]
- MMU subtleties: Lisa's map-based MMU has no 68851 analogue; the Emu68k translation seam must not silently leak paged-MMU semantics. Closed for M1: LisaMMU replaces the paged-MMU path entirely behind `_translate`, and the Pascal core has only the Lisa MMU (docs/m1-cpu-coverage.md). [C]
- License hygiene: no CHM source redistribution; hardware notes written in our own words. [C]
- Lisa OS version: 3.1 for the Lisa 2 family (it matches the released source), Office System 1.0 for the Lisa 1; both run. [C]
- Image format for Profile/Widget: lisarun's raw 532-byte blocks (tag then data), and LisaEm's DC42 form read and written as well (`scripts/hd-image.py`, docs/worklog/2026-12-14-sixty-loose-ends.md). [C]
- Second differential runner: granny-smith (pappadf/granny-smith, MIT) now runs Lisa OS; building it here waits on permission. [TBD]