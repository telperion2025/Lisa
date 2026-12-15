# Replacement boot ROM: interface specification (stage 0)

Stage 0 of [docs/synthetic-roms.md](synthetic-roms.md). This document says
**what** the replacement boot ROM must provide, as seen from the software
that runs after it. It does not say how Apple's ROM does it, and it holds no
68000 code. The implementation session works from this document, the
hardware manual and lisarun's own device models (section 10 of the design).

Sources, in order of weight:

- **The census** (section 1): what Apple's ROMs H and 3A were seen to do in
  136 lisarun runs covering every system the repository runs. [O] marks a
  fact from it.
- **The callers' own definitions**: the Lisa OS equates (`source-LDEQU`) and
  Carthage's kernel. [C] as before.
- [TBD] marks what the census could not settle; section 9 lists the tests
  that will.

Provenance: this document was written by a specification session that had
read RM248's jump-table comments (for the names of entries the census never
saw called) and the hardware notes, which quote RM248. No ROM code is
described or quoted.

## 1. The census

`lisarun --rom-trace FILE` (pascal/src/machine.pas) records, while a run
goes on:

- every entry into the boot ROM from code outside it (through the jump
  table at $FE0080-$FE00C7 or anywhere else), with the registers, and every
  return out of it;
- the first read of each ROM address, and of the serial-number space, by
  each instruction outside the ROM;
- at each hand-off to $20000, a snapshot: the registers, low memory
  $000-$7FF, every MMU segment register, the video latch and the floppy
  controller's shared RAM (`FILE.snapN`);
- after the first hand-off, the first read of each low-memory byte
  ($000-$7FF, supervisor) that no code outside the ROM had written yet:
  a value the software took from the ROM.

`python3 -I scripts/rom-census.py DIR` summarises a directory of traces, and
`scripts/rom-census.sh` runs the whole census again.
The runs were the repository's own regression scripts with a wrapper that
gave every lisarun a trace (2026-12-15, ROM H on lisa1, 2/5 and 2/10, ROM 3A
on macxl, plus ROMs B and F in check-lisa1-roms):

| Script | What it exercised |
|---|---|
| `make carthage-check` (twice) | Carthage on 2/5, 2/10, Mac XL: install, boot, logins, power off, fsck |
| `scripts/check-models.sh` (twice) | memory sizing on every model and size; Office 3.0 on 2/5 and 2/10; MacWorks XL on the Mac XL Widget; the Dual Parallel Port card; no hard disk (Office installer, MacWorks from floppies); 512K; Office 1.0 on the Lisa 1; the Lisa 1 to Lisa 2 upgrade |
| `scripts/install-workshop.sh` | Workshop 3.0 from 9 floppies to a ProFile and its start-up |
| `scripts/check-environments.sh` (twice) | Office and Workshop on one disk, the Environments window |
| `scripts/check-lisa1-roms.sh` (twice) | Lisa 1 boot ROMs B, F, H from the Twiggy |
| `scripts/macworks.sh install`, `check`; `scripts/macworks-plus.sh install` | MacWorks XL 3.0 and MacWorks Plus |
| `scripts/xenix.sh install`, `check`, and both with `WIDGET=1` | Xenix 3.0 on two ProFiles (one on the card) and on the Widget |
| `scripts/install-office.sh`, `install-office-apps.sh`, `check-office-daily.sh` | Office 3.0 install, its applications, daily use |
| `scripts/check-workshop-disks.sh` | Workshop disks 2-9 inside the Workshop |

The summary is in [synthetic-roms-census/report.txt](synthetic-roms-census/report.txt);
the hand-off snapshots kept as golden files are in `tests/rom-golden/`
(section 7).

## 2. What calls the ROM

Only **four** jump-table entries were called in all 136 runs [O]:

| Entry | Called by | Calls |
|---|---|---|
| $FE0088 display a message | MacWorks XL and MacWorks Plus boot code (start-up messages) | 60 |
| $FE0090 read a ProFile/Widget block | every system that starts from a hard disk: the Lisa OS loader (Office 1.0 and 3.0, Workshop), Carthage's boot block, Xenix's | 18,039 |
| $FE0094 read a floppy sector | the Lisa OS loader starting from a floppy, Sony or Twiggy | 5,353 |
| $FE00BC verify a checksum | the Lisa OS (parameter memory and other blocks) | 126 |

None of the others ($80, $84, $8C, $98-$B8, $C0, $C4) was called. They are
for error paths (the OS goes to $FE0084 when it cannot start [C, LDEQU
`prom_monitor`]) and diagnostics; the replacement provides them (section
4), but nothing that works today depends on what they do.

Three more ways into the ROM were seen [O]:

1. **Exceptions during the boot block.** At the hand-off every exception
   vector points into the ROM (section 7.3); the Lisa 1's Office 1.0 boot
   block on a Lisa 2 takes an address error there, and the ROM reports it
   (the `upgrade` check expects that stop: one block read, then an error).
2. **The card call.** With a card in a slot, the ROM copies code from the
   card's ID ROM to $20000 and calls it with the return address on the stack
   (SP $428, return $FE221A, D1 the card id $E002, A1 the card's base
   $FC0001); the code returns with RTS and the ROM goes on to start up from
   its device. Xenix and the card checks run this. Both sides of that call
   are ours to replace (section 8).
3. **Interrupts while the ROM works.** MacWorks takes interrupts while it is
   inside $FE0088: the ROM's message routine runs with the caller's
   interrupt mask, MacWorks' handlers run, and RTE goes back into the ROM
   (9 of the 60 calls).
   So ROM routines must be re-entrant with respect to the caller's
   interrupt handlers and must not lower or raise the mask themselves [O].

## 3. Calling conventions observed

Every call returned to the instruction after the JSR with the stack as it
was (SP + 4 after the return address) [O].

**$FE0090, read a hard-disk block** [O; registers in, C from Carthage boot.s]

- In: D1 the block number (low 24 bits); D2 a timeout ($900000 or
  $1200000 seen); D3 the retry count (low byte, 10; the high word is the
  caller's and comes back unchanged); D4 the sparing threshold (low word,
  3); A1 where the 20-byte header goes (a 12-byte tag area on Office); A2
  where the 512 data bytes go.
- Out: carry clear, D0 = 0, the header at A1 and the data at A2. **A0 comes
  back as $FCD901** (the parallel port VIA's register base). All other
  registers unchanged.
- Errors: no failing call was seen. The replacement returns carry set with
  an error code in D0 [TBD: the codes, section 9 test T1].

**$FE0094, read a floppy sector** [O]

- In: D1 the sector to read ($80000A02, $80000003 and so on: bit 31 set in
  every call, the low 16 bits varying with the sector) [TBD: the packing
  of drive, side, track and sector, T2]; D7 a copy of D1; D2 $300000 (a timeout); A1 the
  12-byte tag buffer; A2 the 512-byte data buffer; and, in every call,
  **A0 = $FCC001** (the floppy controller) and **A3 = $FCDD81** (the COPS
  VIA): the caller supplies the device addresses.
- Out: carry clear; no register changed. D0 was 0 on entry in every call,
  so whether it carries a result is not known [TBD, T2].

**$FE0088, display a message** [O]

- In: A3 the message; D5 and D6 the place on the screen (MacWorks passes
  small numbers, $16-$25, a text row and column).
- Out: A3 just past the message; D5 and D6 moved on (to pixel positions:
  $E6-$10E, $2E-$3D); everything else unchanged.
- [TBD, T3]: how a message ends (length byte or terminator), and the exact
  meaning of D5 and D6 on the way out.

**$FE00BC, verify a checksum** [O]

- In: A0 the first word; D0 low word the number of words minus one ($1F
  for 32 words, as for parameter memory); D1's high word is the caller's.
- Out: A0 past the last word; D0 low word $FFFF; D2 and D3 hold the sum;
  carry **clear when the sum is good, set when it is bad** (25 of 126 calls
  were bad: blank parameter memory and blocks the OS was testing).
- [TBD, T4]: the sum itself. It must agree with what the OS and the ROM
  write into parameter memory, so it is an interface, not a free choice.
  It is to be found from the OS source's own checksum routine (the caller
  side) or by experiment against known-good parameter memory images.

## 4. The jump table

The table at $FE0080 is part of the interface, entry by entry. The
replacement fills every entry; the ones never called get a plain,
documented behaviour.

| Entry | Seen | Replacement |
|---|---|---|
| $80 restart | no | as reset |
| $84 monitor (OS on a fatal error) | no | show the error and the start-up menu |
| $88 display a message | yes | section 3 |
| $8C write MMU registers | no | [TBD from the OS source; stub that returns] |
| $90 hard-disk read | yes | section 3 |
| $94 floppy read | yes | section 3 |
| $98 memory test | no | returns |
| $9C, $A0 | no | return |
| $A4 read MMU registers | no | [TBD] |
| $A8 COPS command | no | [TBD] |
| $AC read the clock | no | [TBD] |
| $B0 display a value | no | the OS's `prom_value`: show a number |
| $B4 contrast | no | set the contrast |
| $B8 beep | no | beep |
| $BC verify a checksum | yes | section 3 |
| $C0 rewrite parameter memory | no | rewrite it with its checksum |
| $C4 read the serial number | no | the OS reads the serial number itself (section 5) |

## 5. Reads of the ROM and the serial number

**The version word** [O]. Only the high byte of $FE3FFC matters to anything
seen: MacWorks XL, MacWorks Plus and their boot code read the **byte**
($02 on ROM H, $03 on ROM 3A) to choose the 720x364 screen or the Mac XL's
608x431. Carthage reads the word and also only uses the high byte
(carthage/sys/cons.pas). The Lisa OS did not read it in any run. So the
replacement reports **$02xx** on the Lisa builds and **$03xx** on the Mac
XL build; the low byte is free. It should be a value of its own (the
design suggests $80) unless a test shows otherwise [TBD: the Workshop
loader's error path compares the word with $0202, worklog 2026-04-08; T5].

**The serial number** [O]. The Lisa OS (Office 1.0, 3.0 and the Workshop)
reads the serial-number space at $FE8000 itself, word by word, taking bit
15 of each word. It never asks the ROM. The bits come from the video state
PROM, which lisarun models from `--serial`; the replacement ROM has nothing
to do with them except, if it shows the serial number, to read it the same
way.

Nothing else in the ROM was read by code outside it. No font, table or
string of the ROM is used by any system.

## 6. Low memory the software takes from the ROM

Every low-memory byte read after the hand-off before code outside the ROM
wrote it [O]. Names from the OS equates where there is one [C].

| Address | Name | Value seen | Read by | Replacement |
|---|---|---|---|---|
| $110-$113 | `prom_screen` | $000F8000 with 1 MB, $00078000 with 512K | Lisa OS, Carthage, Xenix | must: the screen's address |
| $294-$297 | `prom_memsize` | $00100000 / $00080000 | Lisa OS, MacWorks, Carthage | must: last physical byte + 1 |
| $2A4-$2A7 | `prom_byte0` | 0 | Lisa OS, MacWorks, Carthage | must |
| $2A8-$2AB | `prom_realsize` | $00100000 / $00080000 | Lisa OS loaders, MacWorks XL and Plus | must |
| $2AF | | $03 on the 2/10 and Mac XL, $01 on the 2/5 | MacWorks XL and MacWorks Plus boot code | must [TBD, T6]: check-models.sh reads it as the system type (0 Lisa 1, 1 Lisa 2/5, 3 Lisa 2/10 and Mac XL) |
| $1B3 | `prom_bootdev` | 0, 1 or 2 | Lisa OS, MacWorks, Xenix | must [TBD: the rule, T6; the Xenix worklog says it follows parameter memory's start-up device, 2 for the ProFile] |
| $1B2 | | $BF | Lisa OS | [TBD: meaning, T6] |
| $1FC-$1FD | | 0 | Lisa OS | write 0 |
| $200-$203 | | $00CCA403, $00CCA0C5 or 0 | Lisa OS (Office, Workshop) | [TBD, T6]: looks like a left-over value, not a set field |
| $212-$217 | `log_volume`, -, `vol_starts` | 0 | Lisa OS loader | write 0 |
| $2B0-$2B5 | | $2B0: $00 (once $BF); $2B1-$2B5: $85 $80 $BF $85 $00 | $2B0 the Office System and Workshop; $2B0-$2B5 Office 1.0 | [TBD, T6] |
| $100-$183 | `realscreenptr` $160, `altscreenptr` $170, `mainscreenptr` $174 inside | $FF from $100 to $17F, except $110-$113; 0 at $180-$183 | the Lisa OS copies the whole block | the OS reads the block to save it; fill as seen |
| $180-$2FF | the ROM's own variables (the OS keeps out of $180-$200 and $240-$300 [C]) | | MacWorks copies it all | the replacement's variables live here; MacWorks keeps a copy and nothing seen depends on the contents beyond the named fields |
| $480-$483 | | $FFFFFFFF | Lisa OS, Xenix | write $FFFFFFFF [TBD, T6] |
| $4AE-$4AF | | $FFFF | MacWorks XL | [TBD, T6] |
| $428-$42F | | $00FE221A, $00000001 | card code (its return address on the stack) | ours (section 8) |
| $40E-$4DF, $542-$555 | | mostly $FF | the Office System's Environments window | [TBD, T6]: left-overs read as a block |
| $006, $008-$00F, $06C, $074-$077, $07C-$07F, $098-$09B | exception vectors (section 7.3) | ROM addresses | MacWorks, Xenix, the Office System, the boot blocks | must point at working ROM handlers |

## 7. The hand-off to $20000

### 7.1 Registers [O]

The same on every model and ROM revision seen, by device:

| | hard disk | floppy | card call |
|---|---|---|---|
| D0 | $0000AAAA (the boot block's id) | $0000AAAA | 0 |
| D1 | 0 | 0 | $E002 (the card's id) |
| A1 | $1FFEC (header) | $1FFF4 (12-byte tag) | $FC0001 (card base) |
| A2 | $20000 (block) | $20000 | |
| A7 (SSP) | $480 | $480 | $428 |
| SR | $2704 | $2704 | $2710 |

Other registers hold the ROM's working values (D2-D5 the last read's
arguments, A3-A6 its own pointers). The replacement sets D0, A1, A2, SP and
SR as above; whether any boot block depends on D2-D5 or A3-A6 is [TBD, T7].

### 7.2 Memory and MMU [O]

The golden files in `tests/rom-golden/` hold the whole state at the
hand-off: low memory $000-$7FF, the segment registers of all four contexts,
the video latch and the floppy controller's shared RAM.

| File | Machine and device |
|---|---|
| `H-2_5-profile.snap` | Lisa 2/5, ROM H, ProFile |
| `H-2_5-profile-512K.snap` | the same with 512K |
| `H-2_10-widget.snap` | Lisa 2/10, the Widget |
| `H-2_5-sony.snap` | Lisa 2/5, the Sony drive |
| `3A-macxl-widget.snap` | Macintosh XL, ROM 3A, the Widget |
| `H-2_5-card-call.snap`, `H-2_5-card-then-profile.snap` | the card call, then the ProFile start-up |
| `H-lisa1-profile.snap`, `H-lisa1-twiggy.snap` | Lisa 1, ProFile and Twiggy |

Each starts with the lisarun command line that made it. Byte $28 of the
controller's shared RAM changes from run to run and the parameter memory
($C0-$FF there) is whatever the run's `--pram` file held; neither is
compared. The S2 test of the
design compares the replacement's hand-off with these: the fields in
section 6 and 7.1 exactly, the rest reported.

### 7.3 Exception vectors [O]

At the hand-off every vector from 2 (bus error) to 63 points into the ROM:
vectors 2-23 and 32-63 to one handler (its address depends on the device
being started; the upgrade check shows it reporting a boot failure), the
interrupt autovectors 24-30 to a second handler, and the NMI (31) to a
third. The boot
blocks and the systems read several of them before installing their own
(table in section 6). The replacement sets the whole table at the
hand-off: errors to a handler that shows the error and the start-up menu,
interrupts to a handler that clears what it can and returns.

## 8. The card ROM

The ROM-to-card protocol (section 2, item 2) is between two ROMs we write,
so it can change. The census shows Apple's ROM calls the card's code once
at start-up and the card's code returns. What the Lisa OS reads from the
card ROM later was not traced [TBD, T8: extend --rom-trace to the slot
windows]. Until then the replacement card ROM keeps the id word $E002 and
provides start-up code that returns at once.

## 9. Open items and the tests that settle them

| Test | Settles |
|---|---|
| T1 | $FE0090 errors: a block past the end, no drive, a timeout; carry, D0 codes, what the OS does with them |
| T2 | $FE0094's D1 packing and errors: read each track, side and sector of a known image; no disk |
| T3 | $FE0088's message format: dump the bytes at A3 on each call |
| T4 | $FE00BC's sum: from the OS source's checksum routine, checked against parameter memory files |
| T5 | the version word's low byte: run every check with a changed low byte |
| T6 | the meaning of $1B2, $1B3, $200, $2B0-$2B5, $480: change each in the snapshot before the hand-off and see what breaks |
| T7 | the other hand-off registers: clear D2-D5 and A3-A6 before the hand-off and run every check |
| T8 | what the OS reads from a card ROM after start-up |
| T9 | the Lisa 1's Twiggy reads through $FE0094 with two drives (the census has drive one only) |

T5, T6 and T7 are cheap with lisarun: a `--rom-trace` variant that pokes a
value at the hand-off and the existing checks as the judge.
