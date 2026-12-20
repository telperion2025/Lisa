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
- The first 512 KB answers at physical $080000, not 0, and a 1 MB machine's
  boards are at $080000 and $100000; only 2 MB fills the space from 0.
  [S: LisaTest 1.0's memory test fails with RAM anywhere else, and passes
  with it there; ROMs C and H then report `prom_byte0` = $080000 and
  `prom_memsize` = $180000 for 1 MB. worklog 2026-12-20-rom-s-and-ram-base]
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
  - Measured with Apple's diagnostics (docs/worklog/2026-12-20-apple-diagnostics.md)
    [S]: bits 0 (soft error), 1 (hard) and 3 (bus timeout) are low when set;
    bit 4 follows the dot being shown, 1 bright; bit 6 reads 1, the picture
    being "inverse": 0 in memory is bright. Reading $FCF000 clears the soft
    error and the bus timeout, $FCE01C/$FCE014 clear theirs. DIAG1 ($FCE002)
    and DIAG2 ($FCE006) force a soft or hard error on every write while its
    detection is on, with one NMI until it is cleared. An access nothing
    answers ends in a bus error after about 50 us.
  - 68000 timing [C, manual Jul81 "68000"; S, diagnostics]: instructions fit
    memory slots of 4 clocks; an access to the CPU board's registers or a
    2/10's VIAs takes one slot more; an access to a VIA on the E clock ends
    with it.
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
  DSKDIAG (controller listening) reads on VIA1 PB6 [S, LDSONY wait_drv]. Idle,
  the 6504 looks at the drive every 0.6 s and drops DSKDIAG for about 42 us
  (134 us in the Lisa 1's Twiggy ROMs, which LisaTest 1.0 checks)
  [S, ROM A8 and 88 run as black boxes]. 6504 code can hold the shared RAM
  (DIS): the 68000 then gets a bus timeout [S, burn-in disk SHBUS test].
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

## 6a. Floppy drive timing [C unless noted]

`lisarun --floppy-timing drive` (pascal/src/floppyctl.pas, DriveTicks)
times each disk command as the drive would, from the shared parameters
the 6504 copies from its ROM to $10-$1C at reset [C, ROM 88 VAR, SEEK
SeekAlt, LOOP, FORMAT WriTrk, Interface UnClamp], so a program that
changes them gets what it asked for. Sony defaults:

| What | Parameter | Default |
|---|---|---|
| Motor on | MONDLY ($1C) x 5 ms | 79: 395 ms |
| A step | StpDly ($1B) x 100 us | 130: 13 ms |
| Head settling | HEADELAY ($16) x 5 ms | 4: 20 ms |
| Speed change (track class changes) | SCDLY ($15) x 5 ms | 30: 150 ms |
| Motor off after no command | MAXDDLY ($17) x 2/3 s | 9: 6 s |
| Eject | fixed | 750 ms |

A sector passes the head every 12.7 ms on a Sony (12 sectors at 394
rpm out to 8 at 590) and 12.5 ms on a Twiggy (22 at 218 rpm out to 15
at 320) [S, MAME]; the sectors lie 2:1 interleaved, and the disk's
position follows from the time since power-on, so reading a track in
order takes about two turns. The status byte MtrOn ($21) follows the
motor. The Twiggy ROM's shared table is taken to have the same layout
for these [TBD]. The default, `fast`, keeps the earlier fixed 4 ms a
command, so boots stay quick.

Measured (docs/worklog/2026-12-14-sixty-loose-ends.md): the Workshop
3.0 disk 1 on a Lisa 2/5 finishes its start-up disk work at 35 s of Lisa
time with fast timing and 91 s with drive timing; the Office System 1.0
disk t001 on a Lisa 1's Twiggy at 40 s and 99 s.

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

## 7a. The Lisa OS boot unit's hardware touches [C, OS source]

M0 step 5. What the OS's boot unit (the boot-block loader, the LDR unit,
and the start-up code it hands over to) reads and writes in hardware, from
the CHM Lisa OS 3.1 source (images/source/Lisa_Source/LISA_OS/OS: source-LDEQU,
source-LDASM, source-starasm1/2/3, SOURCE-STARTUP). Each is modelled where
lisarun shows it:

| Address | Name in the source | What the boot unit does with it | lisarun |
|---|---|---|---|
| $020000 | `prom_assumes` (LDEQU) | the boot ROM loads the boot block (one 512-byte page, `preloaded`) here and jumps to it; `boot_id` $AAAA marks a real boot block | boot ROM H, unchanged |
| $0110, $0160, $0170, $0174 | `prom_screen`, `realscreenptr`, `altscreenptr`, `mainscreenptr` | the ROM's screen address, then the OS's mapped and unmapped screen pointers | RAM |
| $0294, $02A4, $02A8 | `prom_memsize`, `prom_byte0`, `prom_realsize` | memory size and first physical byte as the ROM's MEMSIZ found them | lisabus RAM sizing (worklog 2026-12-10-rom-memory-sizing) |
| $01B3 | `prom_bootdev` | which device the ROM started up from | RAM, set by ROM H |
| $00FCE800 | `vidlatch` | the video page latch, written when the OS moves the screen | videoframe.pas, lisaio (Q2) |
| $00FCD901 | `disk_control` | the parallel VIA's port B: ProFile busy (PB1) and the other handshake lines | profile.pas (Q5) |
| $00FCC031 | `adr_machinfo` / `adr_ioboard` | the floppy controller's ROM id (6504 $18): negative = a Lisa 2 ("pepsi") board, bits 5/6 the 2/5 and 2/10 differences | floppyctl.pas SonyRomId/TwiggyRomId, now read from the I/O ROM (LoadIoRom) |
| $00FCC015 | `adr_intdisk` (STARTUP) | the built-in disk type (0 Twiggy) from the controller's shared RAM | floppyctl.pas shared RAM |
| $00FCC181 | `par_mem_ptr` (STARASM2) | parameter memory, 64 bytes in the controller RAM, with its checksum | floppyctl.pas PARAM_LO, --pram |
| $00FCE008-$00FCE00E | `ctbit1off/on`, `ctbit2off/on` | the two segment bits that choose the MMU context | lisammu.pas (Q1) |
| $00FCE010 / $00FCE012 | `setupon` / `setupoff` | MMU setup mode on and off around the map writes; done from `safeplace` $7800 | lisammu.pas (Q1) |
| seg << 17 + $8000 / $8008 | `slim` / `sorg` | the segment limit and origin registers, written in setup mode for each segment of the new map (`next_mmu` $20000 between segments) | lisammu.pas (Q1) |
| $00FE0084, $00FE0088, $00FE0090, $00FE0094, $00FE00B0, $00FE00BC | `prom_monitor`, `prom_message`, `prof_entry`, `twig_entry`, `prom_value`, `prom_cksum` | the boot ROM's jump table: restart, display a string, read a ProFile or Twiggy block, display a value, checksum | boot ROM H |
| $00FE3FFC | `prom_version` / `prom_sn` | the ROM's version word, which the loader checks | boot ROM H |

The loader decides the boot device from `dev_type` (0 Twiggy, 1 ProFile,
2 Sony, 3 Widget) and reads the rest of the system through the ROM's
entry points until its own drivers are loaded; nothing else in hardware
is touched before the MMU map is built.

## 8. Slots and expansion [C]

Three expansion slots. Each card answers at its own 16 KB window:
slot 1 at $FC0000, slot 2 at $FC4000, slot 3 at $FC8000 [C, RM248.E
SLOT1L/SLOT2L/SLOT3L = $FC0001/$FC4001/$FC8001]; the card's ID ROM is
read a byte at a time on the odd addresses (RM248.S RDSLOTS, MOVEP), and
an empty slot is found by its bus error. Interrupts: slot 1 on level 5,
slot 2 on level 4, slot 3 on level 3 [C, RM248.K LVL5VCT/LVL4VCT/LVL3VCT,
"I/O SLOT 0/1/2"]. Common cards: Apple's Dual Parallel Port card
(modelled, lisaio.pas TParallelCard), serial cards, the Priam card.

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
| Q2 | Video stride, video latch + page register addresses | **Closed for the emulator (2026-12-13).** A frame is 379 lines of 224 CPU clocks, 60.0 Hz [C, manual Sep82 3.5.5; S, the burn-in disk's video test]. 720x364 shown, 90 bytes a row, no padding, most significant bit leftmost, 1 = black (pascal/src/videoframe.pas, make videotest, 32 checks; the OS screen matches across the Office System, the Workshop and MacWorks); VIDLTCH $00FCE800 [C, RM248 + OS LDEQU `vidlatch`]. The latch's top bit, D7, is the front-panel LED [C, RM248.E DEFVID2 $AF "video latch setting and LED on", RM248.K sets and clears it around its tests]; D6 is not used by the ROM or the OS [S]. The latch has no inverse-video bit: white on black is drawn by software. |
| Q3 | Sony 400 KB sector layout and GCR specifics | **Closed (2026-12-11).** 80 tracks in five speed classes of 12 to 8 sectors, 524-byte sectors (12 tag + 512), the address and data fields, the 6-and-2 nibble table [C, I/O ROM 88 source TABLES/NEWRWADDR/NREAD16]; pascal/src/gcr.pas and sonydisk.pas, make gcrtest (44 checks) and make disktest (48); docs/worklog/2026-12-11-m3-sony-tests.md. |
| Q4 | Twiggy command set and bit timing | **Closed (2026-12-14).** Command set (2026-12-10): the Sony interface with two drives, see section 6 (Twiggy interface); make twiggytest, 371 checks. Timing (M5, steps 695 and 708): the drive's bits are read and written by the 6504, so what the Lisa's software can see of their timing is how long each command takes; `lisarun --floppy-timing drive` gives commands the drive's time: motor on, steps, settling and speed change from the shared parameters, rotation at 218-320 rpm with 22-15 sectors a track [S, MAME floppy_twiggy], 2:1 interleave (section 6a). make fdctest checks it. |
| Q5 | ProFile/Widget command protocol | **Closed (2026-12-10).** The parallel-port handshake, the command bytes, the 532-byte blocks and the status block [C, RM248.B PROINIT..DOCRES, OS SOURCE-PROFILEASM/source-PROFILE]; pascal/src/profile.pas, make hdtest (87 checks), the Office System, the Workshop, MacWorks and Xenix on the ProFile and the Widget. |
| Q6 | I/O board 6504 protocol and I/O ROM entry points | **Closed (2026-12-13).** The shared-RAM command interface (go byte, RWTS commands, IST/IMSK, the restart sequence) [C, I/O ROM 88 source VAR/CMD/LOOP]; pascal/src/floppyctl.pas, make fdctest; the ROM's shared-RAM defaults and id now come from the I/O ROM file itself (LoadIoRom, found through its reset copy loop); ROM entry points that 6504 code handed to the controller calls are modelled at their ROM 88 addresses (Rom6504). The Twiggy ROM keeps IMSK at $FCC089, the interrupt it would raise at $FCC087 and its alive counter at $FCC05D (the Sony ROMs: $FCC059, $FCC05D, $FCC051) [S, 2026-12-20, the controller ROMs run as black boxes]. |
| Q7 | Slot address windows | **Closed (2026-12-13).** $FC0000, $FC4000, $FC8000, 16 KB each, ID ROM on odd bytes [C, RM248.E SLOT1L-SLOT3L, RM248.S RDSLOTS]; section 8. |
| Q8 | Interrupt priority chain (VIA/CSC/... vectors) | **Closed (2026-12-13).** Autovectors [C, RM248.K LVL1VCT-LVL7VCT]: 1 internal I/O (floppy controller FDIR, vertical retrace, the parallel VIA), 2 keyboard (the COPS VIA), 3 slot 3, 4 slot 2, 5 slot 1, 6 RS-232 (the SCC), 7 NMI (memory error, power switch); pascal/src/lisaio.pas IrqLevel, make cputest (cpuexc: every level against every mask). |
