# Independently written replacement ROMs (design sketch)

Status: **ROM S implemented (2026-12-16), stages 2-6 in progress.** The
replacement boot ROM and card ROM are in [roms/synth](../roms/synth/README.md)
(`make synth-rom`, `lisarun --boot-rom S`). They start the Office System,
the Workshop, Xenix, MacWorks and Carthage on every model, and pass the
similarity check; the plan table (section 11) has the state of each stage.
Apple's ROMs stay in `images/roms/` until the switch-over (section 12).

Conventions as in `docs/research/hardware-notes.md`: [C] confirmed from a
primary source, [S] supported by observation or a secondary source, [TBD]
to be found out.

## 1. Why "independently written", not "clean room"

A clean room in the legal sense (Phoenix's PC BIOS, 1984) needs one team
that has read the original and writes a specification, and a second team
that has never seen the original and writes the code from that
specification alone. We cannot honestly claim the second team:

- The language model that would write the code has very likely seen
  Apple's Lisa ROM listings, disassemblies and dumps, which have been
  public for years (bitsavers, the CHM source release, LisaEm, MAME).
  There is no way to prove it has not, or to make it forget.
- This repository holds the RM248 boot ROM source (`images/roms/RM248.*`),
  the I/O ROM 88 source, a ROM H disassembly (`docs/research/rom-disasm/`)
  and the emulator's own notes, which quote them.

So the claim this design makes is narrower and checkable: **the replacement
ROMs are written new, from an interface specification, and are shown by a
mechanical comparison to share no code sequences with any Apple ROM.** The
comparison (section 9) is the evidence, not the authors' good intentions.
The process rules in section 10 lower the chance of copying; the check
catches it if it happens anyway.

## 2. Which ROMs the emulator needs

| ROM | Part | Does lisarun need it? | Replacement |
|---|---|---|---|
| Boot ROM, 68000, 16 KB at $FE0000 (two 8 KB chips, hi/lo) | 341-0175/0176 H; 3A (Mac XL); C (Lisa 1) | **Yes.** Every start-up runs it. | **This design, sections 3-8.** |
| I/O ROM, 6504 floppy controller, 4 KB | 341-0290-B (A8), 341-0281-D (88), 341-0138 (40) | **No.** `floppyctl.pas` models the controller at the command level; without a ROM file it uses built-in shared-RAM defaults (`ShareRom`, `TwiggyShareRom`: 13 and 14 bytes of drive parameters and the ROM id) and says so. | Nothing to write. Keep the built-in tables, document their values as interface data (the id byte and the parameter defaults the Lisa reads), and stop loading the file by default in the ROM-free mode. |
| Dual Parallel Port card ID ROM, 2 KB | 341-0193-A | Only with `--card-hd`. | A small replacement: the id word ($E002 [C]) and start-up code that leaves the card's VIAs quiet (spec section 8). **Done:** `roms/synth/card.s`. |
| Video state PROM (serial number) | on the video board | No. `TLisaIO.SerialWord` makes the 112 serial bits from `--serial`. | Nothing to write. |
| COPS (keyboard, mouse, clock) COP421 ROM | 341-0064 etc. | No. `cops.pas` is a behavioural model. | Nothing to write. |
| ProFile and Widget controller ROMs | 341-0080-B, 341-0288/0289 | No. `profile.pas` speaks the drive protocol itself. | Nothing to write. |
| Macintosh ROM | | No. MacWorks XL and MacWorks Plus bring their own Mac ROM code on disk. | Nothing to write. |

So the work is one boot ROM (in two or three builds) and one tiny card
ROM. Everything else is already ROM-free in lisarun.

## 3. What the boot ROM has to do

In order, from reset. "Must" is needed by software we run; "should" is
what a Lisa owner expects; "may" is optional.

1. **Reset.** At reset the ROM appears at address 0 as well as $FE0000;
   the first long words are the initial SSP and PC (ROM H: SSP $000480,
   PC $FE00F6 [C, the dumps]). The replacement picks its own entry address;
   only the vector layout is fixed. Must.
2. **MMU to a known state.** Set up segment registers so RAM, the I/O
   space ($FC0000) and the ROM ($FE0000, the special space) are reachable,
   using setup mode ($FCE010 on, $FCE012 off) and the context bits
   ($FCE008-$FCE00E) [C, hardware-notes Q1]. Must.
3. **Warm restart check.** RM248 has a "no reset" path that recognises an
   MMU already set up and saves registers for the monitor. The OS's restart
   goes through the jump table instead (below), so this is a may.
4. **Memory sizing.** Find how much RAM is installed (512K-2M, at the top
   of the 2 MB physical space) and store it where the OS reads it:
   `prom_memsize` $294 (last physical byte + 1), `prom_byte0` $2A4,
   `prom_realsize` $2A8 [C, OS LDEQU]. lisarun's RAM layout is in
   `docs/worklog/2026-12-10-rom-memory-sizing.md`. Must.
5. **Self-test.** A real test of RAM (address uniqueness, a pattern),
   the VIAs, the COPS, the floppy controller (its self-test result in shared
   RAM), the video latch, and a ROM checksum. Should; keep it short, and
   skip the slow parts on a warm start or when a key says so.
6. **Video.** Choose the screen page through the video latch $FCE800
   (bit 7 is the front-panel LED [C, Q2]), clear it, and store the screen
   address at `prom_screen` $110 [C, OS LDEQU; Carthage's boot block draws
   its error bar there]. Must.
7. **Parameter memory.** Read the 64 bytes at $FCC181 (odd bytes of the
   controller's shared RAM), check its checksum, and take the default boot
   device, contrast, speaker volume and so on from it; rewrite it through
   the jump table's WRTSUM [C, OS STARASM2 `par_mem_ptr`; lisarun `--pram`].
   A blank or bad parameter memory gives factory defaults (the Xenix
   worklog shows the OS depends on the default boot device being the
   ProFile, 2). Must.
8. **Find the machine.** Read the I/O ROM id at $FCC031: high bit set is a
   Lisa 2 board, clear is a Lisa 1 (Twiggy); bits 5 and 6 tell the 2/5 from
   the 2/10 [C, OS `adr_machinfo`; RM248 SETTYPE]. Scan the three slots
   ($FC0000/$FC4000/$FC8000, ID ROM on odd bytes, an empty slot bus-errors)
   [C, Q7]. Must.
9. **Keyboard and mouse.** Talk to the COPS through its VIA ($FCDD81)
   for the keyboard id, key presses during start-up and the mouse
   (cursor). Must for the menu; the keyboard id is shown at start-up on a
   real Lisa (should).
10. **Choose the boot device.** In priority: a key held at start-up, then
    parameter memory's default, then the built-in disk. The `Apple-n` keys
    the repo's scripts press (Apple-2 for the floppy in the Startup From
    menu; Apple-3 then Apple-2 on ROM 3A) must mean the same on the
    replacement; the full key-to-device map is to be recorded from ROM H's
    observed behaviour per model [TBD]. Must.
11. **Startup From menu.** A screen listing the devices found (built-in
    disk, upper/lower floppy or Sony, parallel-port ProFile, each slot
    card's ports) with keyboard and mouse selection. The look is ours:
    original font, icons and wording, no Apple logo. Should (the scripts
    and anyone without a working default device need it).
12. **Boot.** Read block 0 of the chosen device (ProFile/Widget: 20-byte
    header to $1FFEC, 512 data bytes to $20000; check the header's file id
    for $AAAA [C, Carthage boot.s; OS LDEQU `boot_id`]), set `prom_bootdev`
    $1B3 to the device it came from, and jump to $20000. For the floppy, the
    same with the 12-byte tag (the OS's `twig_entry` path). Must.
13. **Errors.** Show an error code and offer Startup From / Restart. The
    numbers matter only where software or the scripts look at them (ROM H's
    error 75 for "no boot block", 84 for an unformatted ProFile are seen in
    the worklogs) [TBD: list from observation]. Should.
14. **Monitor entry.** `prom_monitor` $FE0084 is where the OS goes on a
    fatal error or a "restart": it takes a message and shows it, then the
    Startup From menu. Must.

## 4. The fixed interface

These are the only parts of the replacement that must match Apple's byte
for byte (address or value), because software reads or calls them. They
are allowed in the similarity check's exceptions list (section 9).

### 4.1 Jump table at $FE0080

Four-byte entries, each a branch to the routine. The offsets and roles are
from the OS's LDEQU equates ($84, $90, $94) and the RM248 jump table
comments (the rest) [C]. Calling conventions are to be written down from
the callers (the OS source, Carthage's boot block, observed Xenix and
MacWorks calls), not from the ROM listing.

| Address | Role | Used by | Priority |
|---|---|---|---|
| $FE0080 | restart (as reset) | [TBD] | must |
| $FE0084 | enter the monitor / Startup From, with a message | Lisa OS loader (`prom_monitor`), Workshop | must |
| $FE0088 | display a message | Lisa OS (`prom_message`) | must |
| $FE008C | write a set of MMU registers | [TBD] | should |
| $FE0090 | read a ProFile/Widget block: D1 block, A1 header buffer, A2 data buffer, D2 timeout, D3 retries, D4 sparing threshold; carry set on error | Lisa OS loader (`prof_entry`), Carthage, Xenix [S] | must |
| $FE0094 | read a floppy sector (tag to A1, data to A2) | Lisa OS loader (`twig_entry`) | must |
| $FE0098 | basic memory test | [TBD] | may |
| $FE009C, $FE00A0 | no operation (return) | | must (as plain returns) |
| $FE00A4 | read MMU registers | [TBD] | should |
| $FE00A8 | send a COPS command | [TBD] | should |
| $FE00AC | read the clock | [TBD] | should |
| $FE00B0 | display a value in decimal | Lisa OS (`prom_value`) | must |
| $FE00B4 | set the contrast | [TBD] | should |
| $FE00B8 | beep | [TBD] | should |
| $FE00BC | verify a checksum | Lisa OS (`prom_cksum`) | must |
| $FE00C0 | rewrite parameter memory with its checksum | Preferences [S] | must |
| $FE00C4 | read the serial number | Office System [S] | must |

The census (step S1, [synthetic-roms-spec.md](synthetic-roms-spec.md))
found only $88, $90, $94 and $BC called in 136 runs of every system; the
rest serve error paths and diagnostics. The spec supersedes the "used by"
column above.

### 4.2 Data at fixed places

| Where | What | Source |
|---|---|---|
| $FE0000 (and 0 at reset) | initial SSP, initial PC | [C] dumps |
| $FE3FFC (`prom_version`, also `prom_sn`) | the version word: ROM C $0211, H $0248, 3A $0341 [C, the dumps]. The Workshop loader compares it with $0202 [S, progress-log 2026-04-08]; the OS's `VERSN_PROM` reads it. | OS LDEQU, STARASM1 |
| $FE3FFE | the word that makes the ROM's checksum come out right [S] | dumps |
| $110 | screen address | OS LDEQU |
| $1B3 | boot device | OS LDEQU |
| $294, $2A4, $2A8 | memory size, first byte, real size | OS LDEQU |
| $180-$200, $240-$300 | the ROM's own variables; the loader leaves them alone | OS LDEQU comment |
| $1FFEC, $20000 | boot block header and boot block | OS LDEQU, Carthage boot.s |
| $486, $488 | cursor position; lisarun's window steers the cursor from there on ROM H and 3A | `display.pas` |

**The version word.** The replacement has to report a version the OS
treats like H (and like 3A for the Mac XL build). The first build should
report $0248 and $0341, then try values of its own (say $0280 and $0380)
and see whether anything changes; a distinct number is better for
honesty and for bug reports, but only if no software rejects it [TBD].

**Variables.** The replacement keeps its own variables inside $180-$200 and
$240-$300, so whatever the OS leaves there stays harmless.

## 5. Model differences

One source, three builds. Most differences are found at run time from the
I/O ROM id; the screen geometry cannot be (the Screen Kit changes the video
hardware), so the Mac XL is its own build.

| | Lisa 1 | Lisa 2/5 | Lisa 2/10 | Macintosh XL |
|---|---|---|---|---|
| Build | `lisa` | `lisa` | `lisa` | `xl` |
| Version word | $02xx (C-like) | $02xx (H-like) | $02xx | $03xx |
| I/O ROM id | $40 / $52 | $A8 | $88 | $88 |
| Floppy | two Twiggy, 860K | one Sony 400K (800K with `--double-sided`) | one Sony | one Sony |
| Hard disk | ProFile on the parallel port | ProFile, external parallel port | Widget, internal (`dev_type` 3) | Widget |
| Screen | 720x364 | 720x364 | 720x364 | 608x431 square dots |
| Runs | Office 1.0, Workshop | Office 3.0, Workshop, Xenix, MacWorks, Carthage | same | MacWorks, Carthage (the Lisa OS does not run on ROM 3A [C, LisaFAQ 3.14.5]) |
| VIAs | E clock | E clock | CPU/4 | CPU/4 |

The Lisa 1 build needs the Twiggy read routine (two drives, its own
command set through the same shared RAM, `docs/research/hardware-notes.md`
section 6). lisarun runs the Lisa 1 on ROM H today; whether a separate
C-like version word matters to Office 1.0 is [TBD].

## 6. Language and toolchain

The ROM is 16 KB, mirrored through $FE0000-$FFFFFF; the last four bytes
are the version and checksum words. Nothing can be bigger.

**Recommended: a 68000 assembly core with the rest in Free Pascal**, built
with the cross toolchain Carthage already uses (`make carthage-tools`:
Free Pascal 3.2.2 for m68k with `-Cp68000`, GNU `as` and `ld`).

- **Assembly** (about 3 KB): the vectors, the jump table, the start-up
  until RAM is known good (no stack exists yet, so the first RAM test runs
  in registers), the exception and NMI handlers, and the register-level
  disk handshakes where timing matters.
- **Pascal** (about 9 KB): memory sizing results, the self-test sequence,
  parameter memory, device discovery, the Startup From menu, the boot
  logic, the text and number display, the COPS conversation. Compiled
  without the RTL, as Carthage's kernel is (its own minimal `system`
  unit), linked at $FE0000 with globals in $180-$200 and $240-$300.
- **Data** (about 2 KB): an original 8-pixel bitmap font (only the
  characters the menus use), original device icons, the strings.
- A build script (`roms/synth/Makefile`) makes the 16 KB image, fills in
  the checksum word, and splits it into the hi/lo 8 KB files lisarun
  loads (`synth_boot_hi.bin`, `synth_boot_lo.bin`), so the same files could
  be burned into two 2764 EPROMs for a real Lisa.

Other options considered:

| Option | For | Against |
|---|---|---|
| All assembly | smallest; full control of the 16 KB | slow to write and review; less like the rest of the project |
| All Pascal | one language | needs a stack before RAM is tested; FPC's 68000 code is roughly twice the size of hand-written code, so 16 KB gets tight |
| A high-level-emulation ROM: a stub whose jump table traps into lisarun, which does the work in its own Pascal | quickest; tiny | runs only in lisarun, never on a Lisa; hides real hardware behaviour the OS relies on; makes the emulator less faithful |

The hybrid is the recommendation: it runs on real hardware, it stays in
Pascal where the logic is, and it fits.

## 7. Emulator changes it needs

- **A ROM revision for it.** `--boot-rom S` (and `--rom-set synthetic`
  choosing S, no I/O ROM file and a synthetic card ROM). The settings
  window's Boot ROM list gains it. **`--boot-rom S` done (2026-12-16):**
  it loads `synth_boot_hi.bin`/`synth_boot_lo.bin` from `build/synth`
  (`--synth-rom-dir`), or `synth_xl_boot_*` with the Mac XL screen on
  `--model macxl`; `tests/test_synth_rom_option.py` checks it with a
  stand-in image.
- **Boot forcing without ROM H's addresses.** Today lisarun's default
  start-up uses PC hooks at ROM H addresses ($FE0AE2, $FE2DC6, $FE1754,
  `bringup.pas`) and turns forcing off for any other ROM. The replacement
  should not need hooks: it reads its boot device from parameter memory,
  so lisarun can force a device by writing parameter memory before reset.
  The same mechanism could then drive ROM H too (it also honours parameter
  memory), and the hooks could go. **Done for S (2026-12-16):** lisarun
  writes 'S', the device and its complement into the boot ROM's own bytes
  of parameter memory (6504 $B0-$B2, `SetRomBootChoice`), and ROM S takes
  that choice first; on the Mac XL, S starts with parameter memory run
  down as 3A does. With S, `--card-hd` uses `synth_card.bin`.
- **`--rom-set synthetic` (2026-12-16):** boot ROM S (unless `--boot-rom`
  names another), `synth_card.bin`, and no I/O ROM file: the floppy
  controller's built-in tables stand in. Nothing is read from `--rom-dir`.
- **No other change to the machine model.** The replacement is real 68000
  code against the modelled hardware; nothing in lisarun knows it is not
  Apple's.

## 8. Testing against the real ROM

### 8.1 Function: the same software, both ROMs

The existing regression scripts, run with `--boot-rom S` as well as H/3A:

| Script | Checks |
|---|---|
| `make carthage-check` | Carthage on 2/5, 2/10, Mac XL: boot, login, power off, fsck. The first target: our own code, the smallest dependency surface (PROREAD, $110, $1B3). |
| `scripts/check-models.sh` | each model boots its system, including the Lisa 1 to Lisa 2 upgrade |
| Office System install and start | desktop, LisaCalc, Preferences (parameter memory), the master-tool first copy (serial number) |
| Workshop install and HD boot | loader's version check, `prom_monitor` on failure |
| `scripts/xenix.sh install`, `WIDGET=1` | Xenix on ProFile and Widget |
| `scripts/macworks.sh`, MacWorks Plus | Finder on 2/5 and Mac XL |

Pass means the same outcome; screenshots of the ROM's own screens will
differ on purpose and are not compared.

### 8.2 Interface: differential traces

- **S1, call census.** Run every script above on ROM H and 3A with a
  lisarun trace of each call into $FE0080-$FE00C7 (entry, registers in,
  registers and memory written out) and each read of $FE3FFC. This fills
  in section 4.1's "used by" and gives the calling conventions from
  observation.
- **S2, hand-off snapshot.** Stop both ROMs at the first instruction at
  $20000 and compare: SR, registers the boot block is known to use, the
  MMU segment registers of context 0, the low-memory fields in 4.2, the
  video latch, the VIA and COPS state, the controller's shared RAM. The
  fields in 4.2 must match exactly; the rest is reported for review.
- **S3, entry-point tests.** A test boot block (like Carthage's) that
  calls each jump-table entry with good and bad arguments (block past the
  end, no disk, timeout) and writes the results to memory; lisarun runs
  it on both ROMs and the results are diffed. The cases become a unit
  test (`make romtest`).
- **S4, start-up keys and menu.** Input scripts (`--input`) that press
  each Apple-n combination and pick each menu entry, on each model, with
  each set of devices attached; the device booted must match.

## 9. The similarity check (no shared code sequences)

`scripts/rom-similarity.py` (stage 1, 2026-12-16) compares a candidate
binary with every Apple ROM in `images/roms/lisa/`: the boot ROMs B, C, D,
F, H and 3A, the parallel card ROM, the I/O ROMs, the video PROM and the
ProFile and Widget controller ROMs. It fails when:

1. **Bytes.** Any run of **16 or more identical bytes** appears in both the
   candidate and an Apple ROM, outside the candidate's exception ranges.
   Windows that are mostly one byte value (padding, blank glyph rows) are
   skipped. The exceptions are only the fixed interface of section 4
   (vectors, the jump table, the version and checksum words) and tables
   whose content the hardware fixes, such as the keyboard's key-code to
   character table.
2. **Instructions.** Both are decoded as 68000 code from every even
   offset (`lisa_emu/tools/disasm.py`), so code behind data or moved to a
   new address still lines up. Each instruction is normalised to its
   mnemonic, size and addressing modes: registers are kept, and constants,
   displacements and addresses are dropped (a branch's size and abs.W
   against abs.L are merged too). Any shared **sequence of 8
   instructions** fails, other than the reviewed idioms in
   `scripts/rom-similarity-idioms.txt` (empty so far). This catches code
   that was copied and then re-addressed.
3. **Strings.** Any printable string of **12 or more characters** is
   shared, case ignored.
4. **Glyphs.** Any glyph of the candidate's font with 10 or more pixels
   set is within **2 pixels** of a glyph in an Apple boot ROM font, with
   the glyphs lined up at any row and shifted up to one column.

The candidate's map file (JSON) gives its exception ranges and where its
font is. The report shows the longest shared byte run, the count of shared
4-, 6- and 8-instruction sequences, and the closest glyph. It goes in the
PR for every ROM change, so the numbers are on the record.

**Tuning (2026-12-16).** The design's first thresholds were 12 bytes and
8-character strings. They were tuned on code and a font that do not come
from Apple:

| Sample | Result |
|---|---|
| Carthage's kernel (51 KB of 68000 code, this project's own), keyboard tables exempted (`scripts/rom-similarity-carthage.sh`) | pass. Longest shared byte run 14 bytes: three `TST.B` instructions on the same soft switches at $FCE00x, which the hardware fixes. Shared 4-instruction sequences 92, 6-instruction 0, 8-instruction 0. Longest shared strings: `" parallel "` (10) and `"bus error"` (9). |
| The public-domain font8x8 (`pascal/src/font8x8.inc`) | pass; its closest glyph is 4 pixels from an Apple glyph |
| Carthage's kernel with 100 bytes of ROM H's reset code spliced in | fails: a 100-byte run, and 8-instruction sequences against all six boot ROMs |
| The same routine re-addressed (every constant changed, reassembled) | passes the byte check, fails the instruction check |
| The Xenix console font (`scripts/xenix-font.txt`), which follows Apple's | fails on 48 glyphs |

So the byte threshold went to 16 and the string threshold to 12, above
what independent code and English text share by chance, and the
instruction check carries the weight for copied code: independent code
shares no 6-instruction sequence at all. `tests/test_rom_similarity.py`
repeats the copied, re-addressed, string and font cases in `make check`,
against a small program written for the test.

Icons are not compared yet: the boot-only ROM of stage 2 has none, and
Apple's are stored compressed. The icon check comes with stage 3, which
adds the Startup From menu.

What it cannot do: prove a structure or an algorithm was not followed.
That is what section 10 is for.

## 10. Process rules

1. **Two kinds of session.** A *specification* session may read anything
   (RM248, the disassembly, the OS source, traces) and writes only
   `docs/synthetic-roms-spec.md`: addresses, register contracts, memory
   fields, observed behaviour, timings. It writes no 68000 code and quotes
   no ROM instructions. An *implementation* session writes the ROM from
   that spec, the OS source's view of the interface, the hardware manual
   and lisarun's traces, and does not open `images/roms/RM248.*`,
   `images/roms/*Listing*`, `images/roms/LisaBootROMInfo*`,
   `docs/research/rom-disasm/`, the I/O ROM sources, or any ROM binary
   except through the similarity script. (The Lisa OS source is allowed:
   it is the ROM's caller, the other side of the interface.)
2. **The spec describes what, not how.** "Returns with carry set and D0
   the error code after D3 retries" is fine; "loops on PB1 then strobes
   CA2" in the ROM's order is not, unless the hardware forces that order
   (then cite the hardware manual or the drive's protocol in
   `profile.pas`, not the ROM).
3. **Own design choices where there is freedom.** Different self-test
   order, different screen layout and font, different variable layout
   inside the allowed areas, different error-screen wording. Where the
   numbers are an interface (error codes software shows or checks), keep
   them and say why.
4. **Provenance in every commit.** Each commit to the replacement names
   the session kind and the sources used.
5. **Honesty in the README.** Call it "independently written", give the
   similarity report's numbers, and say plainly that the authors (human
   and model) have been exposed to Apple's ROM code.

## 11. Plan

| Stage | Delivers | Done when |
|---|---|---|
| 0 | S1 call census and S2 snapshots on ROM H and 3A; `docs/synthetic-roms-spec.md` written from them | every [TBD] in sections 3-5 answered. **Census done (2026-12-15):** [synthetic-roms-spec.md](synthetic-roms-spec.md); its section 9 has the results of the follow-up tests T1-T9 (stage 0b, also 2026-12-15) |
| 1 | the similarity script, tuned, in CI | it passes on Carthage's kernel and fails on a deliberately copied routine. **Done (2026-12-16):** section 9 |
| 2 | boot-only ROM for 2/5 and 2/10: vectors, MMU, memory sizing, video, parameter memory, ProFile/Widget/Sony boot, the full jump table, monitor entry with a plain text screen | `make carthage-check` passes on `--boot-rom S`, then the Office System, the Workshop and Xenix. **Done (2026-12-16):** Carthage, the Office System (installed and started on S), the Workshop with the Environments window, Xenix on ProFiles and the Widget all start on `--boot-rom S` |
| 3 | Startup From menu, start-up keys, error codes, mouse, self-test, beep, contrast | S4 passes; the scripts that press keys work unchanged. **Done (2026-12-16; mouse and self-test 2026-12-20) except contrast:** the menu, Apple-1/2/3, parameter memory's device, error screens with a beep; `scripts/synth-rom-check.sh`. lisarun models no contrast. The self-test covers RAM, the MMU registers, the ROM, the VIAs, the floppy controller, the serial chip and the retrace |
| 4 | Mac XL build | MacWorks XL and Plus reach the Finder; Carthage on `--model macxl`. **Done (2026-12-16):** `synth_xl_boot`; MacWorks XL (check-models macxl), MacWorks Plus, Carthage on the Mac XL |
| 5 | Lisa 1 build: two Twiggies | Office 1.0 and the upgrade path in `check-models.sh`. **Done (2026-12-16):** Office 1.0 installs from Twiggies and starts from the ProFile; the upgrade check passes |
| 6 | the card ROM; boot forcing through parameter memory; `--rom-set synthetic` | lisarun runs every script with no file from `images/roms/`. **Card ROM and parameter-memory forcing done (2026-12-16):** `roms/synth/card.s`; lisarun forces S's device through the ROM's own parameter memory bytes; `--rom-set synthetic` runs with no file from `images/roms/` (boot ROM S, its card ROM, the built-in floppy controller tables), and `scripts/with-boot-rom.sh synthetic` runs a whole script that way |
| 7 | the switch-over and removal (section 12) | the replacements are the default and no Apple ROM is in the tree |

Stage 2 is the main risk: if the Lisa OS loader depends on something
undocumented in ROM H's hand-off state, S2 shows it, and it goes in the spec
as interface.

## 12. End state: Apple's ROMs removed

Apple's ROMs are test references only, and leave the repository once the
replacements pass. Two things in this design need them, so both are made
to work without them first:

- **The similarity check (section 9)** compares against Apple's bytes.
  Before removal, the script writes **fingerprints** instead: a hashed set
  of every 12-byte run and every normalised 8-instruction sequence of each
  Apple ROM, plus a hash per font glyph and string
  (`roms/synth/apple-fingerprints.json`). From then on CI checks new ROM
  builds against the fingerprints. Hashes of short windows cannot be
  turned back into the ROM, so this keeps none of Apple's code.
- **The differential tests (section 8.2)** run both ROMs. Before removal,
  the S2 hand-off snapshots and S3 entry-point results from ROM H and 3A
  are saved as golden files (`tests/rom-golden/`), and the tests compare
  the replacement against those. The function tests (8.1) never needed
  Apple's ROMs.

The switch-over, as one PR once stage 6 is done:

1. `--boot-rom` defaults to the replacement on every model; the
   `--model` table in the README and `docs/settings.md` say so.
   `--boot-rom H|3A|...` keep working for anyone who supplies their own
   dumps with `--rom-dir`, with a plain message when the file is not
   there.
2. The fingerprints and golden files are generated and committed.
3. Removed from the tree: the boot ROM dumps and the I/O, card, Widget,
   ProFile, video and Sun ROMs under `images/roms/lisa/` and
   `images/roms/lisa_rom_collection/`. Recommended in the same PR, since
   they are Apple's ROM code too: the RM248 source files, the boot ROM
   listing and info PDFs and their text, the I/O ROM 88 source zip, and
   `docs/research/rom-disasm/`. The docs keep citing them by name as
   published references (bitsavers and CHM), as they cite the manuals.
4. `scripts/fetch-resources.sh` stops fetching ROMs by default; a
   `--apple-roms` option fetches them for anyone who wants to compare.
5. The bring-up hooks at ROM H addresses (`bringup.pas`) go, since boot
   forcing works through parameter memory (section 7).
6. Every regression script runs once more with `images/roms/` gone, to
   prove nothing still reads it.

Removing files from the tree does not remove them from git history: every
earlier commit still holds them. Rewriting the history to drop them is a
separate decision (it breaks every clone and fork, and every open
branch), and is left to the repository owner.

