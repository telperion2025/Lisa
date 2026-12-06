# COPS / Keyboard-Mouse Input Research (fleet-coder request)

Status: compiled 2026-12-06. Marks per house convention. This note answers the
immediate M2 gate: ROM H polls VIA2 (`FE2DBE`/`FE2D38`) for input packets.

## 1. Confirmed architecture facts [C]

- **Two COPS chips, not one.** The keyboard itself contains a COPS that
  sends key-up/key-down over a **bidirectional serial line**; a second
  COP421 on the I/O board bridges that line to the 68000 through a
  6522 VIA parallel port. (Hardware Reference Manual Jul81, p.26.)
- The I/O-board **COP421** also owns the clock/calendar, soft power
  switch, and mouse; the 6504 owns the floppy. Preference settings are
  kept in the FDC's static RAM while power is off. (LisaFAQ 3.14/3.3.)
- **Keyboard VIA (the one ROM polls) wiring** [C, HRM p.26]:
  - `PA0-PA7` = `CD0-CD7`, the COPS parallel data bus.
  - `CA1` must be programmed as an **input that latches COPS data into
    the Peripheral A register** (IRA/ORA).
  - `CA2` must be programmed to **handshake back** to the COPS, i.e.
    acknowledge that the byte was latched. This is the mechanism the ROM's
    poll loop waits on.
  - Peripheral B port on the same VIA carries `CR/ CRDY PR/ FDIR VC2 VC1
    VC0 ENC` (contrast latch strobe incl. DEN on PB2, CVSD encode line).
- **Keyboard interrupt: level 2, vector `$68`**; NMI (level 7) can come
  from power fail, memory error, or a programmed keyboard reset key.
  (HRM p.7-8, table in docs/manuals excerpt.)
- Hardware Reference Manual Jul81 pp.26-36 contains the full protocol:
  "COPS Command Timing" (p.28), "Reset Codes" (p.31), "Key codes" (p.32),
  "Mouse Commands" (p.34), "Mouse Data" (p.35), clock/calendar (p.36).
  **Our in-repo excerpt cuts off at p.26** — fetch the full djvu text
  (see §4) before implementing the packet layer.

## 2. Primary source: the COPS ROM disassembly [C]

bitsavers has the **actual Lisa COP421 program disassembly with
comments** ("read keyboard and mouse buttons", send routines):

- `http://bitsavers.org/pdf/apple/lisa/hardware/COP421/lisacop.txt`
- Same directory holds `COP421-HZT_LisaIO.zip` (the binary dump already
  in `images/roms/lisa_rom_collection/`).

bitsavers blocks automated downloads; fetch on the dev machine and commit
the text under `docs/manuals/` with a provenance header. The COP421
instruction set (LDD, SKE, LBI, RMB, CAB, XIS, JP...) is the National
COPS4xx family — 4-bit MCU; a small from-scratch COP421 interpreter (or
a behavioral model cross-checked against it) is the M2 unit.

## 3. Differential oracle: LisaEm notes [C]

- LisaEm structure doc: `https://lisa.sunder.net/LisaProjectDocs.txt`
  (cops.c/cops.h = COPS421 + a queue of keyboard/mouse/date/reset codes,
  MAXCOPSQUEUE 512; via6522.c = both VIAs; videostaterom.c = serial# code).
  Read for behavior comparison only, never as implementation source.
- **Tracing and scripted input** (modern fork, arcanebyte/lisaem):
  - PR #74: `LISAEM_CPU_TRACE_START` (start CPU trace when PC first
    reaches an address), `LISAEM_KEYBOARD_FILE` (`^A` + byte = **raw COPS
    key code**; ~5 reads/sec, unattended), `LISAEM_SCREEN_DUMP`,
    `LISAEM_FLOPPY_AT`.
  - PR #85: `LISAEM_MOUSE_FILE` (`move X Y`, `click X Y`, `dclick X Y`
    in 720x364 screen pixels).
  - Build the fork on the dev machine, boot ROM H from the same ROM
    images in `images/roms/`, trace the first few million instructions
    plus PC checkpoints into the ROM menu/input poll loop, and keep the
    trace in `docs/research/traces/` (large files: do not commit raw;
    commit checkpoints + hashes).

## 4. Schematics / service material [C]

- bitsavers I/O board schematic dirs:
  - `http://bitsavers.org/pdf/apple/lisa/hardware/Lisa_1_IO_Board/`
    (incl. `050-4008-K_Lisa_IO.pdf`, `620-0117-P-1of1.pdf`)
  - `http://bitsavers.org/pdf/apple/lisa/hardware/Lisa_2_10_IO_Board/`
  - also `Lisa_1_Motherboard/` and `Lisa_2_10_Motherboard/` siblings.
- `Lisa_Hardware_Manual_Sep82.pdf` (bitsavers) — the updated manual.
- `Kato_-_Lisa_Hardware_19851012.pdf` (bitsavers development_history
  memos) — first-party notes on manual/Lisa 2 state.
- `Lisa_Do-It-Yourself_Guide.pdf` (sun_remarketing) — VIA test section.
- `029-0176-A_Lisa_Parallel_Interface_Card.pdf` — the dual-VIA parallel
  card (Profile) protocol reference, needed for M4.
- Reverse-engineered PCBs with parts notes: `github.com/alexthecat123/Lisa-PCBs`.
- Full OCR text of the Jul81 manual (32KB+ readable via the archive.org
  stream page; full file via fetch): item
  `bitsavers_applelisahReferenceManualJul81_5868842`.
- Video/serial PROM and ROM 88 gaps: see resource-catalog.md "wanted" list
  (341-0261D binary; MMI 6309-J video-state PROM dump, normal variant).

## 5. Implementation guidance for the immediate gate

1. Fetch lisacop.txt + full manual djvu text (§2/§4) and read pp.26-36.
2. Model VIA2 (keyboard VIA) with the PA/CA1/CA2 latch-handshake
   semantics first; the ROM poll loop only needs CA1 latch + CA2 ack +
   CA1 interrupt flag → level 2 to make progress.
3. Feed a synthetic key packet matching the HRM key-code table once
   extracted; verify the ROM menu reacts; only then wire the mouse
   (mouse packets differ in framing — see p.34-35).
4. Differential: replay the same scripted keycodes through LisaEm
   (PR #74 raw COPS code path) and compare our VIA-level byte stream.
