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

## 3. Memory and the Lisa MMU [C/S — partially verified]

From the CS460 hardware notes (which align with the hardware manual) and
verified against the RM248 boot ROM listing (LisaBootROMListing_djvu.txt,
DTC/IA; RM248.M.TEXT equates match):

- RAM: 512 KB minimum, 2 MB maximum, in 512 KB increments.
- Addressing is **segmentation**: address lines A23–A17 (7 bits) select one of
  **128 segments**; A16–A0 (17 bits) are the offset (top 8 = logical page,
  low 9 = 512-byte displacement). Physical = `SORG[11:0] << 9 | displacement`
  (21-bit physical, 2 MB). [C, manual + RM248]
- Each segment has two 16-bit registers: **SORG** (origin/base, MMU reg at
  base+8) and **SLIM** (limit+access, base+0). Only low 12 bits are
  significant (`ANDI #$0FFF` in RM248 MMU test). [C, RM248]
  - SORG bits 0–11: physical base page number (units of 512 bytes). [C]
  - SLIM bits 0–7: segment length in two's complement (512-byte pages);
    `$00` = full/any access allowed, `$FF` = 512 bytes. Bits 8–11: access
    control. Upper 4 bits don't-care. [C, manual; control-bit meanings
    partially confirmed by RM248 values below]
- MMU register address map (special I/O space, map disabled / SETUP): segment
  number in A23–A17, bit 15 set (MMU register select), bit 14 clear (map off),
  bit 3 selects SORG(1) / SLIM(0). Examples from RM248 equates: [C]
  - `MMU0L=$00008000`, `MMU0B=$00008008`; `MMU126L=$00FC8000`, `MMU126B=$00FC8008`;
    `MMU127L=$00FE8000`, `MMU127B=$00FE8008`; step per segment = `$00020000` (ADR128K).
- RM248 limit/access values (confirming control-field encoding): [C, RM248]
  - `MEMLMT=$0700` (memory segments, R/W), `IOLMT=$0900` / `$0901` (I/O space;
    $0901 “no reset feature”), `SPLMT=$0F00` (special I/O/ROM space),
    `INVPAG=$0C00` (invalid page). Inverses/masks also present (`NMEMLMT=$08FF`, etc.).
  - Access control, bits 11-8 [C, 2026-12-12: manual Jul81 table; OS
    MMPRIM/LOADER `mmureadonly`=5, `mmustack`=6, `mmureadwrite`=7, `mmuio`=8,
    `mmuabsent`=$C, `mmuspecial`=$F; RM248.E ROM4K builds use IOLMT $0800]:
    $4 read-only stack, $5 read-only, $6 read/write stack, $7 read/write,
    $8 and $9 I/O space, $F special I/O; any other value is "page invalid".
    Bit 8 clear marks a stack segment. A write to a read-only segment is
    taken as a bus error [S: OS EXCEPASM VALID_ADDR refuses writes to
    mmureadonly segments].
- SETUP/context: `SETUPON=$00FCE010` / `SETUP off=$00FCE012`; contexts 4 sets,
  selected by `SEG1ON/OFF $00FCE00A/$00FCE008`, `SEG2ON/OFF $00FCE00E/$00FCE00C`;
  supervisor accesses always translate through context 0; SEG1/SEG2 select the
  context for user-mode accesses and for setup-mode register access. [C, patent
  4,926,316 "Context 0 is selected by the CPU during the supervisory mode";
  Hardware Manual Sep82; ROM H MMUTST2 and the Workshop loader depend on it]
- Faults/errors: limit failure generates a **bus error** (68000 vector 2,
  `BUSVCTR=$0008` in RM248). Hard/soft memory errors assert NMI (`NMIVCT=$007C`)
  and latch the physical error address; memory error address latch
  `MEALTCH=$00FCF000` holds high 16 bits (segment+page) of the physical address.
  System status register `STATREG=$00FCF801` reports cause bits. [C, manual + RM248]
  - Status bits (RM248 equates): `SFER` bit 0 (soft error), `PBIT` bit 1 (hard/parity),
    `VRBIT` bit 2 (vertical retrace), `VIDBIT` bit 4, `CSBIT` bit 5 (HSync),
    `INVIDBIT` bit 6. (Manual Jul81 text names bits 6/7 as serial-number data/sync,
    the older design; ROM H tests bit 6 for inverse video and reads the serial
    number at $FE8000.) [C, 2026-12-12]
- This is Apple's own MMU design, *not* a Motorola 68851-style paged MMU.

**Interrupts, VIAs and status register (2026-12-10).**
- Levels [C, manual Jul81 "Fixed priority interrupts"]: 7 NMI, 6 RS-232,
  5-3 expansion slots, 2 keyboard, 1 all other internal (floppy
  controller, hard disk interface, video). Internal devices autovector.
- VIA wiring [S, MAME lisa.cpp]: the VIA at $FCDD81 (stride 2) is the
  keyboard/COPS VIA on level 2; the VIA at $FCD901 (stride 8) is the
  parallel-port VIA, its IRQ merged into level 1 with the floppy
  controller's FDIR and video retrace. FDIR also appears on $FCDD81 PB4,
  which the Workshop's level 1 handler tests [S, MAME; consistent with the
  OS code at $5208E0].
- VIA clock [S, MAME]: the 68000 E clock, CPU/10 (509 kHz on a Lisa 2;
  faster on the 2/10 and Mac XL).
- Status register $FCF801 is active low [C, manual]: bit 0 soft error,
  1 hard error, 2 vertical retrace (0 = retrace interrupt pending),
  3 bus timeout, 4 video bit, 5 horizontal sync. The OS level 1 handler
  tests bit 2 and, in its retrace routine, accesses $FCE018 and waits for
  bit 2 to read 1 [C, OS code at $520952]. Vertical retrace: 60 Hz;
  $FCE01A enables, $FCE018 disables (and clears); off at reset [C].

**Stack segments [C, 2026-12-10].** For a stack segment (SLIM type $6) of
L pages, the OS loader (`OS/source-LDASM.TEXT`, "if access = stack") stores
L-1 in the SLIM length byte and moves the origin to origin + L - $100. The
valid pages are therefore the top L of the segment: page >= $FF - limit,
and the stack grows down from the top. MAME's `lisammu.cpp` uses the same
rule [S]. The emulator previously allowed pages 0..limit, which made the
Workshop loader's switch to user mode end in a double bus fault.

Closed 2026-12-12 (Q1): access-control semantics (above); invalid page and
limit faults are bus errors [C]; read-only writes are modelled as bus errors
too [S]; the status
register is active low (above); bit 6 is INVIDBIT on ROM H, and the serial
number is read as data words at $FE8000, not through status bits 6/7.

**Emulation impact:** the Lisa MMU slots behind `Emu68k._translate`.
Implementation shape: 128 (SORG, SLIM) pairs per context (4 contexts), logical
address = segment (A23–A17) + offset (A16–A0), physical = (SORG&0xFFF)<<9 |
(offset&0x1FF), with SLIM limit+access checks raising bus error. Nothing from
the Emu68k paged-MMU code paths is reusable.

## 4. Video [C/S — partially verified]

- 720×360 active pixels, 1 bpp monochrome, ~59.68 Hz frame (22,321.429 Hz line).
  374 total lines (360 active); 886 dot clocks/line (720 active). Dot clock 20 MHz.
  Screen aspect 4:3, dot aspect 2:3 (taller-than-square pixels; Mac XL mod kit
  made them square). [C, manual]
- Frame buffer lives in main RAM. Video fetches a 16-bit word once every 4 CPU
  clock cycles; 1=dark (off), 0=bright (on). [C, manual]
- Stride/packing: 720/8 = **90 bytes per active line** (45 words). RM248 code
  uses row offsets in 90-byte increments (`R1=R0+90`, etc.) and defines
  `RBYTES .EQU 90 ; BYTES FOR EACH DISPLAY ROW` (USERINT branch) and
  `SCRNBASE .EQU $110 ; ptr to base address for video page`. [C, RM248]
  360*90 = 32,400 bytes active bitmap. Any extra padding/total stride beyond 90
  bytes/line remains **[TBD]** (confirm against OS video driver / full layout).
- Video address latch/page: low 15 bits of video refresh address controlled by
  video circuit; high 6 bits from **video address latch `VIDLTCH=$00FCE800`**
  (I/O space), field VA20..VA15 in D5–D0. Power-on indeterminate. [C, manual + RM248]
  RM248 defaults: `DEFVID=$2F` (“default setting for video latch, end of 512K
  board in slot 1”), `DEFVID2=$AF` (“default video latch setting and LED on”).
  ROM sets/resets page during boot (e.g. `MOVE.B #DEFVID2,VIDLTCH`, computes page
  from memory size via `LSR.L #6` then stores to VIDLTCH). [C, RM248]
- Vertical retrace interrupt at start of retrace; enable `$00FCE01A` / disable
  `$00FCE018` (masked at power-on/reset). Status register bit 2 = VR. [C, manual + RM248]

[TBD] Confirm total stride/padding (90-only vs wider), bit/byte ordering within
words against OS video driver, and exact meaning of high VIDLTCH bits beyond VA20..VA15/LED.

**Emulation impact:** `video.py` should model a 720×360 bitmap with 90-byte rows
(pending stride confirmation), a writable video page/latch register at $00FCE800
(VA20..VA15, LED bit as in DEFVID2), and refresh timing tied to the master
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

**Floppy controller interface** [C, ROM 88 source and Lisa OS source;
2026-12-10]. The Sony controller ROM's source (`images/roms/
lisa_rom_collection/Lisa_IO_ROM_88_Sources.zip`: `VAR`, `CMD`, `LOOP`,
`TABLES`, `SEEK`, `WAITROM`) and the OS's Sony code (`OS/SOURCE-SONYASM`,
`OS/source-ldmicro` = LDSONY) agree on the interface:
- The 68000 sees the 6504's RAM as the odd bytes of $FCC000-$FCC7FF: 6504
  address A is at $FCC001 + 2A. [S] It repeats at $FCC800-$FCCFFF (A11 not
  decoded): MacWorks Plus 1.0 starts floppy writes with its go byte at
  $FCC801. Command block: $FCC001 go byte, $03
  command (or mask), $05 drive ($80 = the Lisa 2's one drive), $07 side,
  $09 sector, $0B track, $0F format confirmation ($FF), $11 error status.
  $FCC031 is the ROM id ($88 on ROM 88; the OS reads a negative id as a
  Lisa 2 I/O board). $FCC041 clamped ($FF), $FCC059 IMSK, $FCC05F IST.
  Sector buffer: 12-byte tag at $FCC3E9, 512 data bytes at $FCC401.
- Go bytes: $80 handshake, $81 disk command (0 read, 1 write, 2 unclamp,
  3 format, 4 verify, 5/6 format/verify track, 7/8 read/write without
  checksum, 9 clamp), $83 seek, $84 call 6504 code, $85 clear IST bits,
  $86/$87 set/clear IMSK bits, $88 wait in ROM ($69 then $96 restarts),
  $89 drop dead (the OS sends it before powering off). The 6504 clears
  the go byte when it takes a command; disk commands then end with IST
  bit 6 and FDIR = IST bit 7 AND IMSK bit 7.
- (The source's `RwtsCmd .Equ 091` is a transcription slip: its own
  comments and the OS use $81.)
- FDIR reads on VIA2 PB4 (LDSONY's shutdown polls it) and drives level 1;
  DSKDIAG (controller listening) reads on VIA1 PB6 [S, LDSONY wait_drv].
- Modelled in `pascal/src/floppyctl.pas` at this level (no 6504 core,
  IWM or GCR); see `docs/worklog/2026-12-10-floppy-controller.md`.

**Emulation impact:** `io_board.py` = 6504 interpreter + I/O ROM + VIA +
SCC + parallel-port glue, coordinated by the master scheduler. The 6504
needs its own tiny core (a 6502-family core is small); the I/O ROM image
is part of the required ROM set in the catalog.

## 6. Storage [C unless noted]

- **Twiggy (FileWare) 5.25":** ~871 KB per diskette, two drives on the
  Lisa 1; the media/drives were unreliable and third-party software was
  scarce because of them (Wikipedia) [C]. Known hardest emulation target.

**Twiggy interface** [C, boot ROM RM248.B (TWGBOOT, TWGREAD, CMDCHK,
CLRFDIR, EJCTDSK) and RM248.E equates (NEWTWIG = 1), OS
OS/source-twiggy.text (INIT_TWIGGLOB, TWIG_INT), OS/source-mover.text
(Twiggy equates, ISTWIGIN, DINT), OS/source-LDTWIG.TEXT, ROM 88 VAR.Text;
2026-12-10]:
- The Lisa 1 I/O board's 6504 (I/O ROM 40, 341-0138) has the same
  shared-RAM interface as the Lisa 2's Sony controller, which grew out of
  it: go byte, command, drive, side, sector, track at $00-$05, error status
  $08, IST $2F, the 12-byte tag and 512 data bytes at $1F4/$200.
- Two drives: $00 the upper (drive 1), $80 the lower (drive 2). IST bits
  0-2 are the upper drive's disk inserted, button, command done (3 their
  OR); bits 4-7 the same for the lower. IMSK bit 3 / bit 7 enable them.
  FDIR is IST AND IMSK, bit 3 or 7.
- $25 / $27 non-zero: a disk in the upper / lower drive; $30-$37 the
  internal IOB (last command); $0B the self-test result; $18 the ROM id,
  $40 for 341-0138-D/E and $52 for -F: positive, so the boot ROM sets
  SYSTYPE 0 (Lisa 1). The ROM copies its 14-byte parameter table to
  $10-$1D at reset.
- Media: 46 tracks a side, two sides, sectors per track 22 (tracks 0-3),
  21 (4-10), 20 (11-16), 19 (17-22), 18 (23-28), 17 (29-34), 16 (35-41),
  15 (42-45): 851 blocks a side, 1702 in all. The OS numbers side 1's
  tracks from 45 down to 0 and keeps side 1 track 23 for spares (1684
  file-system blocks; sparing table at its sectors 0 and 13).
- DC42 images of Twiggy disks (bitsavers bits/Apple/Lisa/twiggy,
  encoding byte $54) hold the 1702 blocks in physical order: side 0
  tracks 0-45, then side 1 tracks 0-45.
- Boot ids (RM248.B DVCECHK): 0 = upper Twiggy on a Lisa 1 (the internal
  hard disk on a Lisa 2), 1 = lower Twiggy (the Sony drive on a Lisa 2),
  2 = ProFile. A Lisa 1 with invalid parameter memory defaults to the
  ProFile.
- Modelled in `pascal/src/floppyctl.pas` (Twiggy = True); see
  `docs/worklog/2026-12-10-lisa1-twiggy.md`. Not known yet [TBD]: where
  the Twiggy ROM keeps IMSK, the drive type byte $0A, and the bit-level
  timing (the controller ROM is not run).
- **Sony 3.5" 400 KB:** single drive on Lisa 2 family; double-density
  GCR, 800 sectors/1024 bytes... [TBD exact sector/track layout from OS
  driver].
- **ProFile:** external 5 MB, parallel-port interface, also sold as 10 MB
  variants [C].

**ProFile interface** [C, boot ROM RM248.B (PROINIT, STAT01, FINDD2,
SENDRSP, WFBSY/WFNBSY, DOCRES) and the OS driver (OS/SOURCE-PROFILEASM,
OS/source-PROFILE, OS/source-LDPROF); 2026-12-10]:
- The parallel VIA: the ROM addresses it at $FCD901, the OS at $FCD801,
  registers 8 bytes apart (the board decodes the two VIAs on A10; the
  keyboard VIA is $FCDD81 to the ROM and $FCDC01 to the OS, 2 apart).
- Port B: PB0 OCD (0 = cable connected), PB1 BSY (0 = busy; also on CA1,
  the OS waiting for its edge by interrupt), PB2 ENBL (0), PB3 DIR (1 =
  drive to host), PB4 CMD (0 = asserted). Keyboard VIA PB7 low resets the
  drive, PB5 resets the parity latch.
- Handshake: host asserts CMD; the drive puts a response on port A and
  asserts BSY; the host reads it without handshake (register 15), writes
  $55 there and releases CMD; the drive does the work and releases BSY.
  Responses: $01 to start, command + 2 after the six command bytes, $06
  after a write's data.
- Command bytes, written to register 1: command (0 read, 1 write, 2
  write-verify), block (3 bytes), retry count, sparing threshold. A read
  returns 4 status bytes and 532 bytes; a write takes 532 bytes, then the
  host does the $06 handshake and reads 4 status bytes.
- Block $FFFFFF is the status (spare table) block: "PROFILE" and spaces
  (13 bytes), device number (3; the OS takes its middle byte as the drive
  type, 0 = ProFile), firmware (2), block count (3; 9728 on a 5 MB
  drive), bytes per block (2).
- The OS remaps the low 4 bits of the block number (9:1 on top of the
  drive's 5:1) and checks its own header checksum; the drive just stores
  532 bytes per block.
- Modelled in `pascal/src/profile.pas`; see
  `docs/worklog/2026-12-10-profile-hard-disk.md`.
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

| # | Question | Status / where the answer will come from |
|---|---|---|
| Q1 | SORG/SLIM encoding, fault vector, status register | **Closed (2026-12-12).** SORG/SLIM 16-bit, low 12 bits significant; SORG=base page (<<9), SLIM=len[7:0]+access[11:8]; reg addrs $00008000/$00008008+seg<<17; SETUP $00FCE010/$00FCE012; SEG1/2 $00FCE008/0A/0C/0E. Access codes [C, manual table + OS MMPRIM/LOADER constants]: $4 RO stack, $5 RO, $6 RW stack, $7 RW, $8/$9 I/O (OS mmuio=8, ROM4K IOLMT $0800, ROM IOLMT $0900), $F special, anything else ($C INVPAG) page invalid. Limit and invalid-page faults are bus errors ($0008) [C, manual]; a write to a read-only segment is taken as a bus error too [S: the manual lists read-only access; the OS's VALID_ADDR in EXCEPASM refuses writes to mmureadonly segments]. NMI on hard/soft mem err ($007C); MEALTCH $00FCF000 holds A20-A5 (RM248.S shifts it left 5 to get the physical address); STATREG $00FCF801 active low. Bits 6/7: the Jul81 manual's serial-number data/sync is the older design; ROM H tests bit 6 as INVIDBIT (RM248.K INVTST) and both ROM (RM248.S RDSERN) and OS (SERNUM) read the serial number as data words at $FE8000. Evidence: docs/worklog/2026-12-12-m1-mmu-verification.md. |
| Q2 | Video stride, video latch + page register addresses | **Partially closed (2026-12-06, RM248 + HW manual):** 720x360 active, 90 bytes/row (R offsets +90), VIDLTCH $00FCE800 (VA20..VA15 in D5-D0), DEFVID $2F, DEFVID2 $AF (LED+page2F), VR enable/disable $00FCE01A/$00FCE018. **Remaining:** total stride/padding, word bit/byte order, high VIDLTCH bit meanings, confirm vs OS video driver. |
| Q3 | Sony 400 KB sector layout and GCR specifics | OS floppy driver source |
| Q4 | Twiggy command set and bit timing | **Command set closed (2026-12-10):** the Sony interface with two drives, see section 6 (Twiggy interface). **Remaining:** bit-level timing and GCR, which need a 6504 core running 341-0138. |
| Q5 | ProFile/Widget command protocol | OS Profile/Widget driver; LisaEm |
| Q6 | I/O board 6504 protocol and I/O ROM entry points | I/O ROM dump; LisaEm source |
| Q7 | Slot address windows | hardware manual (full PDF, catalog) |
| Q8 | Interrupt priority chain (VIA/CSC/... vectors) | hardware manual; RM248 |
