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
- [TBD] marks what is still open; section 9 gives the results of the
  follow-up tests.

Provenance: this document was written by a specification session that had
read RM248's jump-table comments (for the names of entries the census never
saw called) and the hardware notes, which quote RM248. No ROM code is
described or quoted.

Carthage, named below, was this project's own Pascal Unix. It was removed
from the repository on 2026-12-28 (it is in the history up to commit
1cd62e9). What the census and the tests saw it do is kept here as evidence;
its check can no longer be run.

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
| `make carthage-check` (twice; since removed) | Carthage on 2/5, 2/10, Mac XL: install, boot, logins, power off, fsck |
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
- Errors: no failing call was seen in the census, and the probe (section
  9, T1) could not make one: lisarun's ProFile model answers a block past
  the end of the disk (9728 and $FFFFFF on a 9728-block ProFile) and the
  ROM returned carry clear, D0 = 0 (for block 9728 it also left $04000000,
  the drive's status bytes, in D1). Real error codes need a drive that
  fails; the replacement follows the floppy routine's convention, carry set
  and a code in D0, and no software seen depends on the codes.

**$FE0094, read a floppy sector** [O]

- In: D1 = drive << 24 | side << 16 | sector << 8 | track, the four bytes
  of the floppy controller's command block (T2: the controller's own log
  shows the same drive, sector and track for each call). The drive byte is
  $80 for the Lisa 2's Sony and the Lisa 1's lower Twiggy and $00 for the
  Lisa 1's upper Twiggy (T9); side is 0 except on two-sided Twiggy reads.
  D7 a copy of D1; D2 $300000 (a timeout); A1 the
  12-byte tag buffer; A2 the 512-byte data buffer; and, in every call,
  **A0 = $FCC001** (the floppy controller) and **A3 = $FCDD81** (the COPS
  VIA): the caller supplies the device addresses.
- Out: carry clear and no register changed. On an error (T2): **carry set
  and the code in D0**. After a start-up from the hard disk every call
  failed with $27 after a long wait (the timeout in D2), with a disk in the
  drive: the routine relies on the drive state the ROM's own floppy
  start-up leaves, and the OS calls it only after starting from a floppy.

**$FE0088, display a message** [O]

- In (T3): A3 a **zero-terminated** string of capital letters, digits and
  punctuation (MacWorks sends its version line, a copyright line,
  "LOADING." and single dots); D5 the text row ($12, $1A, $1B); D6 the
  column ($16-$3A).
- Out: A3 just past the terminating zero; D6 the column after the text
  (column + length); D5 the row converted to a pixel line, row x 10
  ($12 -> $B4); everything else unchanged. MacWorks prints "LOADING." and
  then a dot at a time by passing the returned D6 back.

**$FE00BC, verify a checksum** [O]

- In: A0 the first byte; D0 low word the number of words minus one ($1F
  for 32 words, as for parameter memory; its high word is the caller's);
  **D1's low word chooses the layout** (S3 probe, 2026-12-16):
  - **0: the words are next to each other**, as in any block in RAM. The
    Office System calls it so (D0.w $1F, A0 in its own memory; seen by the
    ROM implementation thread, whose first sum of the other layout made
    the Office System stop with error 10738).
  - **not 0: the words are a byte apart**: each word's high byte at A0,
    its low byte at A0+2, the next word at A0+4, the way parameter memory
    sits on the odd bytes of the floppy controller's RAM ($FCC181,
    $FCC183, ...). The bytes in between are not read; A0 may be odd.

  D1's high word does not matter.
- Out: A0 just past the last word (first byte + 2 or 4 x the number of
  words); D0 low word $FFFF, its high word unchanged; **D3 the sum and D2
  the last word read, both with the high word 0**; carry **clear when the
  sum is good, set when it is bad** (25 of 126 calls in the census were
  bad: blank parameter memory and blocks the OS was testing). Every other
  register unchanged.
- The sum: start at 0; for each word, add it to the sum (16 bits, the
  carry dropped) and rotate the sum left one bit. The block is good when
  the sum ends at 0. For example $1234 $5678 $9ABC $DEF0 gives $FFD3 (bad),
  and four zero words give 0 (good). The OS writes parameter memory so
  that it sums to 0, so the replacement must use exactly this sum.
- History: T4 (stage 0b) found the sum with D1 = 0 and the words next to
  each other. The first S3 probe set every unused register to a value of
  its own, so D1 was not 0 and the ROM read the words a byte apart; that
  was written here as the only layout for an hour, until the Office System
  on the replacement showed otherwise. The probe now runs both layouts
  (D1 = 0 and D1 = 1, and D1 = $D1D10000 to show the high word is ignored).

**Register use, all entries** (S3 probe, 2026-12-16: every register set to
a value of its own before each call). $90 changes only D0 and A0 on a good
read (and D1 on a read past the end); $88 only A3, D5 and D6; $BC only D0,
D2, D3 and A0; $9C and $A0 nothing. Each returns with SP as it was. The
replacement keeps to this; `scripts/rom-probe.sh` checks it.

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
XL build; the low byte is free (T5: with every read from outside the ROM
answered $0280 on the Lisa models and $0380 on the Mac XL, every check
passed). The replacement uses its own low byte, $80. (The Workshop
loader's error path compares the word with $0202, worklog 2026-04-08; both
$02xx values take the same path.)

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
| $110-$113 | `prom_screen` | $000F8000 with 1 MB, $00078000 with 512K (logical: logical 0 is the first byte of RAM) | Lisa OS, Carthage, Xenix | must: the screen's address |
| $294-$297 | `prom_memsize` | $00180000 with 1 MB, $00100000 with 512K (RAM starts at $80000; $00200000 with 1.5 and 2 MB) | Lisa OS, MacWorks, Carthage | must: last physical byte + 1 |
| $2A4-$2A7 | `prom_byte0` | $00080000; 0 with 2 MB | Lisa OS, MacWorks, Carthage | must |
| $2A8-$2AB | `prom_realsize` | $00100000 / $00080000 | Lisa OS loaders, MacWorks XL and Plus | must |
| $2AF | | $03 on the 2/10 and Mac XL, $01 on the 2/5 | MacWorks XL and MacWorks Plus boot code | must: check-models.sh reads it as the system type (0 Lisa 1, 1 Lisa 2/5, 3 Lisa 2/10 and Mac XL) |
| $1B3 | `prom_bootdev` | 0, 1 or 2 | Lisa OS, MacWorks, Xenix | must: the start-up device code, below |
| $1B2 | | $BF | Lisa OS | free (T6) |
| $1FC-$1FD | | 0 | Lisa OS | free (T6) |
| $200-$203 | | $00CCA403, $00CCA0C5 or 0 | Lisa OS (Office, Workshop) | free (T6) |
| $212-$217 | `log_volume`, -, `vol_starts` | 0 | Lisa OS loader | write 0 |
| $2B0-$2B5 | | $2B0: $00 (once $BF); $2B1-$2B5: $85 $80 $BF $85 $00 | $2B0 the Office System and Workshop; $2B0-$2B5 Office 1.0 | free (T6) |
| $100-$183 | `realscreenptr` $160, `altscreenptr` $170, `mainscreenptr` $174 inside | $FF from $100 to $17F, except $110-$113; 0 at $180-$183 | the Lisa OS copies the whole block | the OS reads the block to save it; fill as seen |
| $180-$2FF | the ROM's own variables (the OS keeps out of $180-$200 and $240-$300 [C]) | | MacWorks copies it all | the replacement's variables live here; MacWorks keeps a copy and nothing seen depends on the contents beyond the named fields |
| $480-$483 | | $FFFFFFFF | Lisa OS, Xenix | free (T6); it is the word above the hand-off stack |
| $4AE-$4AF | | $FFFF | MacWorks XL | free (T6) |
| $428-$42F | | $00FE221A, $00000001 | card code (its return address on the stack) | ours (section 8) |
| $40E-$4DF, $542-$555 | | mostly $FF | the Office System's Environments window | not changed in T6 (section 9) |
| $006, $008-$00F, $06C, $074-$077, $07C-$07F, $098-$09B | exception vectors (section 7.3) | ROM addresses | MacWorks, Xenix, the Office System, the boot blocks | must point at working ROM handlers |

**RAM starts at $80000** [O, 2026-12-20]. Until then lisarun put all RAM
at physical 0, which no Lisa under 2 MB does. With it at $80000, ROMs C, H
and 3A map logical 0 onto $80000, put the screen in the last 32 KB (video
latch $2F with 1 MB) and report the values above. The golden files were
made again that day; nothing else in them changed but the MMU origins and
the controller's clock bytes. Apple's burn-in disk and LisaTest 1.0, 2.2 and
3.0 read no ROM variable beyond this table, and of the jump table only $BC.

**Memory the ROM did not use reads as ones** [O, 2026-12-16]. At ROM H's
hand-off, RAM above the low-memory area is all $FF (checked at $800,
$10000, $80000 and $F0000 on a 2/5 with 1 MB; the golden files show the
same for $480-$7FF outside the fields above). The ROM implementation
thread found this is interface: on a disk with both the Office System and
the Workshop (`check-environments.sh`), the Environments code reads RAM it
never wrote, somewhere above $800, and with RAM left zeroed the start-up
stopped in LisaBug ("Level 7 Interrupt") after 200 blocks. Copying ROM H's
$180-$5FF did not help; filling RAM above $480 with $FF did. So the
replacement leaves all RAM it does not use as $FF.

**The start-up device and $1B3** [O, 2026-12-16]. On ROM H the start-up
device comes from the high nibble of parameter memory's byte 4 (the
floppy controller's RAM at $C4, address $FCC189), when parameter memory's
checksum is good; with a bad checksum (run down, all $FF) the ROM uses 2.
$1B3 gets the same code. Found by changing that byte alone in a valid
parameter memory and starting a Lisa 2/5 with a ProFile and the Office
floppy (`--no-forcing`):

| High nibble | Started from | $1B3 | A1 at the hand-off |
|---|---|---|---|
| 0 | the hard disk (on the 2/5 the ProFile; on the 2/10 the Widget) | 0 | $1FFEC |
| 1 | the floppy (Sony) | 1 | $1FFF4 |
| 2 | the ProFile on the parallel port | 2 | $1FFEC |
| 3, 4, 5, 6, A, E (slot devices; none attached) | no hand-off | | |

The low nibble made no difference ($20-$2F all gave 2). With no hard
disk, codes 0 and 2 do not fall back to the floppy: there is no hand-off.
lisarun with no `--pram` starts with parameter memory all zero, a good
checksum and code 0, which is why most golden files have $1B3 = 0; the
Xenix and run-down files (`H-2_5-pram-xenix`, `H-2_5-pram-run-down`)
have 2. The Xenix driver reads the hard disk through the ROM only when
$1B3 is 2 (worklog 2026-12-11), so the replacement must set $1B3 to the
code exactly. What the ROM shows when the device is missing is the start-up
menu's business (stage 3).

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
SR as above. Nothing depends on the rest (T7): with D2-D5 and A3-A6 set
to 0 at every hand-off, Carthage, the Office System on all models, the
Lisa 1, MacWorks XL, the card, the no-hard-disk start-ups, Xenix and the
Environments window all passed their checks.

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
| `H-2_5-profile-1_5M.snap`, `H-2_5-profile-2M.snap` | Lisa 2/5, ProFile, 1.5 MB and 2 MB (added 2026-12-16) |
| `H-2_10-widget-512K.snap` | Lisa 2/10, the Widget, 512K |
| `H-2_5-pram-run-down.snap`, `H-2_5-pram-xenix.snap` | Lisa 2/5, ProFile, parameter memory run down (bad checksum) and as Xenix leaves it: $1B3 = 2 |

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
at start-up and the card's code returns. After that (T8: `--rom-trace` now
logs reads of the slot windows) the Office System reads only the card ROM's
first two bytes, the id $E0 $02 at base+1 and base+3; every other read is
of the card's two VIAs (base+$2000 and base+$2800), by the card's start-up
code and by the OS's own driver. So the replacement card ROM needs the id
$E002 and start-up code; that code reads the VIAs' registers at
base+$2011-$2061 and base+$2811-$2861 (it puts them in a known state), and
the replacement's start-up code should leave them the same way [TBD: the
values, from the card's start-up writes, before the card ROM is written].

## 9. The follow-up tests (stage 0b)

All nine were run on 2026-12-15 against ROM H (3A on the Mac XL). Tools:
`scripts/rom-probe.sh` boots a ProFile whose boot block
(`tests/rom-probe/probe.s`) calls $FE0090, $FE0094 and $FE00BC with chosen
arguments and prints what came back; lisarun's `--handoff-poke`,
`--handoff-clear-regs` and `--version-read` change the hand-off for a whole
run, and the regression checks are the judge (Carthage on three models;
`check-models.sh 2/5 2/10 macxl lisa1 card floppy`, which covers the Office
System, Office 1.0, MacWorks XL from the Widget and from floppies, and the
card; `xenix.sh check`; `check-environments.sh`).

| Test | Result |
|---|---|
| T1 $FE0090 errors | Not settled: lisarun's ProFile model answers blocks past the end, so the ROM returned no error (section 3). No software seen depends on the codes. |
| T2 $FE0094 numbering and errors | D1 = drive, side, sector, track bytes; errors are carry set and D0 the code ($27 seen) (section 3) |
| T3 $FE0088 format | a zero-terminated string; D5 row, D6 column (section 3) |
| T4 $FE00BC sum | add each word, rotate left one bit; good at 0. D1's low word chooses words next to each other (0) or a byte apart: found by the S3 probe on 2026-12-16 (section 3) |
| T5 version low byte | free: all checks passed with $0280 and $0380 |
| T6 unexplained low memory | free: all checks passed with $1B2 = 0, $1FC = $FFFF, $200-$203 = 0, $2B0-$2B5 = 0, $480-$483 = 0 and $4AE-$4AF = 0 at the hand-off (section 6). The Environments window's block ($40E-$4DF, $542-$555) was not changed: it is only read when that window runs, and is left for the implementation to fill as the ROM's own variables need |
| T7 hand-off registers | free: all checks passed with D2-D5 and A3-A6 cleared (section 7.1) |
| T8 card ROM after start-up | only the id is read (section 8) |
| T9 the Lisa 1's lower Twiggy | the same numbering as T2, drive byte $80 for the lower drive, $00 for the upper |

What the replacement must still match exactly is therefore: the four
entries' conventions above (and plain returns or a working monitor for the
rest), the version word's high byte, the fields marked "must" in section 6,
D0/A1/A2/SP/SR and the vectors at the hand-off, and the card id.
