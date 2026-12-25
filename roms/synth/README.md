# roms/synth: the independently written Lisa boot ROM

This directory builds **ROM S**, a replacement for Apple's Lisa boot ROM
(H on the Lisa 2, 3A on the Macintosh XL, C on the Lisa 1), and a
replacement for the ID ROM of Apple's Dual Parallel Port card. The design
is [docs/synthetic-roms.md](../../docs/synthetic-roms.md); the interface it
implements is [docs/synthetic-roms-spec.md](../../docs/synthetic-roms-spec.md).

    make carthage-tools      # once: the m68k cross assembler and Free Pascal
    make synth-rom           # build/synth/synth_boot_{hi,lo}.bin and the rest
    build/lisarun --boot-rom S ...
    build/lisarun --rom-set synthetic ...   # S, its card ROM, no Apple ROM file at all
    make synth-rom-check     # its own checks (scripts/synth-rom-check.sh)

`scripts/with-boot-rom.sh S CMD...` runs any other script (check-models,
Carthage, Xenix, MacWorks) with `--boot-rom S` added to each lisarun run
(`--macxl` becomes `--model macxl`); `scripts/with-boot-rom.sh synthetic
CMD...` adds `--rom-set synthetic` instead.

## What it is, honestly

"Independently written", not "clean room" (design section 1). The code here
was written new, by a language model working with the project's author,
from the interface specification, the hardware notes, lisarun's own
Pascal and black-box runs of lisarun. Apple's ROM sources, listings,
disassemblies and binaries were not opened while writing it; they were
only run (as ROM H in lisarun, to observe behaviour from outside) and
compared mechanically by `scripts/rom-similarity.py`. But the model has
very likely seen Apple's Lisa ROM listings and dumps in its training, and
there is no way to prove otherwise. So the claim is the narrower one the
design makes: the comparison shows no shared code sequences, strings or
glyphs (numbers below).

## Files

| File | What |
|---|---|
| `defs.inc` | addresses and constants (MMU, VIAs, floppy controller, low memory) |
| `rom.s` | reset, MMU set-up, RAM sizing and test, the vectors, the jump table at $FE0080 and its small entries, text output, exceptions, the hand-off |
| `disk.s` | the ProFile/Widget read ($FE0090), the floppy read ($FE0094), parameter memory, the COPS, the expansion slots |
| `test.s` | the self-test beyond RAM, the mouse pointer, COPS commands |
| `boot.pas` | the start-up logic in Free Pascal: model and memory banner, start-up keys, device choice, the Startup From menu, error screens |
| `card.s` | the Dual Parallel Port card's ID ROM: id $E002 and start-up code |
| `gen-font.py`, `finish.py`, `rom.ld`, `build.sh` | the font (from lisarun's own `font8x8.inc`), padding, version word, checksum word, chip split, link map and similarity map |

The boot ROM's builds: `synth_boot` (Lisa 1 and Lisa 2, version word
$0280) and `synth_xl_boot` (the Macintosh XL's screen, $0380). Each is a
16 KB image plus its two 8 KB chips (`_hi` even bytes, `_lo` odd bytes)
and a `.map.json` for the similarity check.

## What it does

From reset: maps I/O and the special space, sizes RAM by writing a
signature into each 128 KB segment, maps the first contiguous run from
logical 0, tests it (address, complement, then ones), puts the screen at
the top of memory, sets the low-memory fields the Lisa OS reads (section
4.2 of the design), and runs the self-test: the registers of MMU contexts
1-3 (before RAM), the ROM's own checksum, a timer register pair of each
VIA, the floppy controller idle, the serial chip's baud registers, and a
vertical retrace. A failure, also of RAM, is named on the screen and the
ROM waits in the menu. Then it runs the start-up code of any Dual Parallel
Port card,
then listens briefly for start-up keys and picks a device:

1. a key held at power-on: Apple-1 the hard disk (on a Lisa 1, the upper
   floppy drive), Apple-2 the floppy, Apple-3 the hard disk;
2. the boot ROM's own choice in parameter memory (lisarun writes it for
   its boot forcing);
3. parameter memory's start-up device (byte 4, when its checksum is good);
4. otherwise the floppy, then the hard disk.

A boot block (id $AAAA) is started at $20000 with the registers and low
memory the OS expects. With nothing to start, or after an exception in
the boot block, it shows the Startup From menu (Apple-1/2/3, or the mouse: click a
device's line) and beeps on an error; the power button there turns the Lisa off. Every jump-table entry exists: $88, $90, $94, $B0, $BC and $C0
work as the spec says; $B8 beeps; the rest return (lisarun models no
contrast, and the OS never calls them [spec section 3]).

## Checked

All with `--boot-rom S` (2026-12-16; again 2026-12-20 as the worklog
`2026-12-20-rom-s-and-ram-base.md` says):

- `scripts/synth-rom-check.sh`: device choice for every model and device
  set, start-up keys, parameter memory, memory sizes 512K-2M, menus,
  exception screen and beep, the card in each slot, similarity.
- `make carthage-check` (Lisa 2/5, 2/10, Macintosh XL).
- `scripts/check-models.sh`: Office System 3.0 on the 2/5 and 2/10, no
  hard disk, 512K and 1M, the card, MacWorks XL on the Mac XL Widget,
  Office 1.0 on the Lisa 1, the Lisa 1 to Lisa 2 upgrade.
- `scripts/check-environments.sh`: Office System and Workshop on one disk.
- `scripts/xenix.sh install` and `check`, also with `WIDGET=1`.
- `scripts/macworks-plus.sh install`.
- `scripts/rom-probe.sh --boot-rom S` (every entry-point case) and
  `scripts/rom-compare.sh S` (the hand-off against ROM H's snapshots).

## Similarity (design section 9)

`python3 scripts/rom-similarity.py build/synth/synth_boot.bin --map
build/synth/synth_boot.map.json` against every Apple ROM in
`images/roms/lisa/` (B, C, D, F, H, 3A, the card ROM, the I/O, video and
disk controller ROMs), on the build of 2026-12-20:

| | `synth_boot` | `synth_xl_boot` | `synth_card` |
|---|---|---|---|
| longest shared byte run outside the exceptions (fails at 16) | 12 bytes, at $00DA: MMU set-up writes whose addresses and values the hardware fixes | 12 bytes, the same | 9 bytes |
| shared 8-instruction sequences outside the exceptions (fails at 1) | none | none | none |
| for scale: shared 4- and 6-instruction sequences | 58 and 18 | 58 and 18 | 0 and 0 |
| shared strings, 12+ characters | none | none | none |
| closest font glyph (fails at 2 pixels) | 4 pixels ('=') | 4 pixels | no font |
| result | pass | pass | pass |

`scripts/synth-rom-check.sh` runs the check on all three.

The exceptions in the map are the 68000 vector table and jump table
($0-$C7, their layout is fixed by the interface) and the version and
checksum words ($3FFC-$3FFF).
