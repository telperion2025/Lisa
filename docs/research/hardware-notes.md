# Apple Lisa — Hardware Research Notes (M0 deliverable)

Status: M0 research phase, compiled 2026-12-06. Confidence marks per house
convention: [C] confirmed (primary source agrees), [S] strong secondary
evidence, [TBD] verify against the Lisa OS 3.1 source or boot ROM listing
before implementation. Every section ends with **Emulation impact** items.

Primary sources used: the LisaFAQ (lisafaq.sunder.net), the Apple *Lisa
Hardware Reference Manual* (July 1981, bitsavers), the boot ROM assembly
listing intro (RM248, DTC collection), CS460 Lisa hardware course notes,
and Wikipedia. See `docs/research/resource-catalog.md` for full links.

## 1. Models and configurations [C]

Four dealer configurations (LisaFAQ 3.3.1):

| Model | Floppy | Hard disk | Notes |
|---|---|---|---|
| Lisa 1 (Jan 1983) | 2× Twiggy (FileWare) 5.25" | external ProFile 5 MB (Lisa 2/5 style setups) | first GUI mass-market machine, US$9,995 base |
| Lisa 2 (Jan 1984) | 1× Sony 400 KB 3.5" | external ProFile 5 MB ("Lisa 2/5") | Lisa 1 owners offered free upgrade: drives + **boot ROM and I/O ROM replaced**, I/O board modified |
| Lisa 2/10 | 1× Sony 400 KB | internal Widget 10 MB | 1.8 A power supply |
| Macintosh XL (Jan 1985) | 1× Sony 400 KB | internal Widget 10 MB | rebranded 2/10 with MacWorks XL; optional screen mod kit for **square pixels** |

Most configurations are unusable without a hard disk; Lisa OS boots from
the Office System disks but expects a Profile/Widget for the system volume.
Expansion: three slots [S]; external 5/10 MB ProFiles could be chained.

**Emulation impact:** `machine.py` model table already encodes this;
the Lisa 1→2 upgrade path means a Lisa 1 emulator must also accept the
upgraded (post-1984) boot ROM/I/O ROM combination [S].

## 2. CPU and buses [C]

- Motorola MC68000 at 5 MHz, big-endian, no FPU, no paged MMU on-chip.
- The Lisa predates the 68010; virtual memory is done with the external
  Lisa MMU (below) plus software task switching.
- Asynchronous bus; 68000 CLK driven from the board; the E clock (for
  6800-family peripherals such as the I/O board's 6504) runs at one tenth
  of the CPU clock (CS460 notes) [S].

**Emulation impact:** the `lisa_emu.core.cpu.Emu68k` interpreter covers
this exactly; model="68000", copro disabled. E-clock ratio matters only
when the 6504 I/O CPU timing is implemented (M4+).

## 3. Memory and the Lisa MMU [S — key facts]

From the CS460 hardware notes (which align with the hardware manual):

- RAM: 512 KB minimum, 2 MB maximum, in 512 KB increments.
- Addressing is **segmentation**: address lines A17–A23 select one of
  **128 segments**; the remaining lines are the offset within a segment,
  so a segment can be up to 128 KB.
- Each segment has two registers: **SORG** (segment origin — where the
  segment lives in physical memory) and **SLIM** (segment limit — size,
  validity, and which address space is accessed).
- The OS must initialize SORG/SLIM for all segments; on a segment fault
  the MMU interrupts the 68000 and puts the segment and page number in a
  status register, so software can log soft errors and map out bad pages.
- This is Apple's own MMU design, *not* a Motorola 68851-style paged
  MMU. Wikipedia describes it as an "ad hoc protected memory
  implementation."

[TBD] Exact SORG/SLIM register encoding, the map-RAM layout, the fault
vector and the status-register format: to be verified against the boot
ROM RM248 listing (`docs/manuals/lisa-boot-rom-asm-listing-intro.txt` is
the fetched intro; full listings in the catalog) and the Lisa OS source's
MMU setup routines.

**Emulation impact:** the Lisa MMU slots behind `Emu68k._translate`.
Implementation shape: 128 (SORG, SLIM) pairs, logical address = segment
(A17–A23) + offset (A1–A16), physical = SORG base + offset, with
segment-limit and validity checks raising the Lisa's fault path. Nothing
from the Emu68k paged-MMU code paths is reusable.

## 4. Video [S]

- 720×364 pixels, 1 bpp monochrome, ~60 Hz; the pixel aspect is taller
  than square (the Mac XL mod kit existed specifically to make pixels
  square) [C].
- Frame buffer lives in main RAM (not a separate video card memory); the
  boot ROM sets a "video latch" and a **video page** register — the RM248
  revision log repeatedly mentions "default video page to last / $2F",
  "reset to first video page for boot", and adding a video pattern test
  on power-on [C from ROM listing intro].
- CS460 notes describe latched memory-mapped video output circuitry [S].

[TBD] Exact scanline stride/padding (90 visible bytes per line of a
wider fetch), the video latch register address and the page-register
encoding — verify from the full RM248 listing and the OS video driver.

**Emulation impact:** `video.py` should model a 720×364 bitmap with the
real stride/padding (needed because Lisa OS writes raw scanlines), a
writable video page/latch register, and refresh timing tied to the master
scheduler. No host shortcuts inside memory access (spec §5).

## 5. I/O board [S]

- A separate I/O board with its own **6504 CPU** (a 6502 variant) runs
  from its own I/O ROM and handles the keyboard, mouse, floppy, hard disk
  and parallel/serial handshakes [S — the Lisa 1→2 upgrade swapped the
  I/O ROM and modified this board, per Wikipedia].
- **6522 VIA** parallel/timer peripherals (the July 1981 hardware manual
  excerpt in `docs/manuals/` details the 6522 port assignments, CA1/CA2,
  CB1/CB2 control lines) [C for the 6522 presence and registers].
- **Z8530 SCC** dual serial ports [S].
- Parallel port for the ProFile [S].
- Keyboard/mouse: a COPS-class controller (the bitsavers tree has a
  COP421 subdirectory for Lisa keyboard/interface parts) [S].
- Software-controlled power on/off and floppy eject are done through
  this board (LisaFAQ 3.3.1) [C].

**Emulation impact:** `io_board.py` = 6504 interpreter + I/O ROM + VIA +
SCC + parallel-port glue, coordinated by the master scheduler. The 6504
needs its own tiny core (a 6502-family core is small); the I/O ROM image
is part of the required ROM set in the catalog.

## 6. Storage [C unless noted]

- **Twiggy (FileWare) 5.25":** ~871 KB per diskette, two drives on the
  Lisa 1; the media/drives were unreliable and third-party software was
  scarce because of them (Wikipedia) [C]. Known hardest emulation target.
- **Sony 3.5" 400 KB:** single drive on Lisa 2 family; double-density
  GCR, 800 sectors/1024 bytes... [TBD exact sector/track layout from OS
  driver].
- **ProFile:** external 5 MB, parallel-port interface, also sold as 10 MB
  variants [C].
- **Widget:** internal 10 MB (2/10, Mac XL); error 84 boot faults are a
  known Widget failure mode (LisaFAQ 3.7) [C].
- Lisa OS device model treats devices as files with named pipes; the OS
  source's disk driver code documents the sector-level command protocol
  for all of these [S].

**Emulation impact:** Sony before Twiggy (M3 before M5, per spec §7);
DC42 image format is what LisaEm uses and has tooling we can reuse as a
reference for image conversion (its README documents dc42 sector-copy
tools) [S].

## 7. Boot ROM and boot process [C on existence, S on flow]

- The Lisa boots from a small **boot ROM** (the RM248 listing) plus the
  **I/O ROM** on the I/O board; the RM248 revision history runs from
  1/28/82 through at least 9/6/83, covering RAM tests, video circuitry
  tests, video page defaults, RAM address uniqueness tests, and boot
  "not ready" fixes [C from the listing intro].
- Boot flow: power-on tests → boot ROM loads the boot block from the
  selected device → boot block loads the Lisa OS kernel → kernel builds
  MMU maps → Office System/Workshop environments [S].
- The boot ROM assembly source survives in full (RM248.\*.TEXT files,
  see catalog) — a rare primary reference for exact hardware register
  addresses [C on availability].

**Emulation impact:** the M2 "frame zero" milestone runs the real boot
ROM; the RM248 source plus the CHM Lisa OS source give ground truth for
every register touch. This is the emulator's single biggest advantage.

## 8. Slots and expansion [S]

Three expansion slots (slot devices are memory-mapped through the MMU
segment map) [S]. Common cards: serial, parallel, 5/10 MB ProFile host
adapters. [TBD] exact slot address windows.

## 9. ROM/disk image set required for development

1. Boot ROM (Lisa 1 and Lisa 2 variants; the Lisa 1→2 upgrade replaced
   both ROMs) — dumps and full assembly source available, see catalog.
2. I/O ROM (6504 firmware).
3. Video state ROM (LisaEm can decode a serial number from a "video state
   ROM" dump — implies a small serial-number ROM on the video board)
   [S from LisaEm tooling].
4. Lisa OS 3.1 + Office System 7/7 boot disks (TOSEC set, 32 disks).
5. MacWorks XL disks for the Mac XL environment (TOSEC set includes
   MacWorks; see catalog).

All items: exact URLs in `docs/research/resource-catalog.md`; download via
`scripts/fetch-resources.sh`. Storage policy per README: presumed
abandonware, development use, removed on rights-holder request.

## 10. Open questions register (to clear before/while implementing)

| # | Question | Where the answer will come from |
|---|---|---|
| Q1 | SORG/SLIM encoding, fault vector, status register | boot ROM RM248 listing; Lisa OS source MMU setup |
| Q2 | Video stride, video latch + page register addresses | RM248 listing; OS video driver |
| Q3 | Sony 400 KB sector layout and GCR specifics | OS floppy driver source |
| Q4 | Twiggy command set and bit timing | OS Twiggy driver; LisaEm as differential runner |
| Q5 | ProFile/Widget command protocol | OS Profile/Widget driver; LisaEm |
| Q6 | I/O board 6504 protocol and I/O ROM entry points | I/O ROM dump; LisaEm source |
| Q7 | Slot address windows | hardware manual (full PDF, catalog) |
| Q8 | Interrupt priority chain (VIA/CSC/... vectors) | hardware manual; RM248 |
