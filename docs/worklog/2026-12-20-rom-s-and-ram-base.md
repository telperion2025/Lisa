# 2026-12-20: RAM at $80000, and what Apple's diagnostics said about ROM S

Follows `2026-12-20-apple-diagnostics.md`. Research and implementation; the
original ROMs were only run, as black boxes, and compared by
`scripts/rom-similarity.py`.

## RAM starts at $80000

lisarun put 512K, 1M and 1.5M of RAM at physical 0. LisaTest 1.0's memory
test expects the first 512K at $80000, as on the real boards, and failed. Now
RAM starts there unless 2 MB is fitted (`lisabus.pas` `SetRamBytes`). A saved
state from before keeps its RAM at 0 and still loads.

With that, LisaTest 1.0 (Lisa 1) and 2.2 (2/5, 2/10) end on "LisaTest has
verified that this system is working properly". 2.2 used to say "a failure has
been found" with every part passed.

What had to follow:

- The 14 golden hand-off files, made again with `UPDATE=1
  scripts/rom-compare.sh H`. Only the memory fields, the MMU origins, the
  video latch and the controller's clock bytes changed.
- **Carthage** took the end of RAM for its size, and gave user processes
  kernel addresses as physical ones: `init` died. It would have done so on a
  real 1 MB Lisa. Fixed with `rambase`.
- The host mouse (`osmouse.pas`) and the bring-up hooks took places in low
  RAM for physical addresses. MacWorks Plus's install script lost its
  pointer; the window's mouse in the ROM's menu would have too.
- **ROM S** sized such a machine correctly already, but its monitor entry
  ($FE0084) saved the message before it knew where RAM starts, and lost it.

## ROM S on Apple's diagnostics

LisaTest and the burn-in disk run on ROM S as on ROM H: the same clean round
on the 2/10, and the same two errors on the 2/5, whose I/O board the disk was
not made for. These disks use one entry of the jump table ($BC, the checksum)
and no low memory beyond the spec's table.

New in ROM S:

- the mouse in the Startup From menu: click a device's line;
- a self-test of the MMU registers, the ROM, both VIAs, the floppy controller,
  the serial chip and the vertical retrace. A failure is named and the ROM
  waits in the menu instead of starting up. Each of the seven was seen to
  fail, the ROM with a wrong bit in the image (kept in
  `synth-rom-check.sh`), the others on a lisarun altered to have that fault;
- a device that fails as the start-up choice is not read a second time;
- a floppy inserted while the menu waits starts up on a Lisa 2 (it was taken
  for the Lisa 1's upper drive and passed over).

The serial test found that lisarun's Z8530 read registers 12, 13 and 15 as 0.
They read back now, as the data sheet says.

Similarity, both images: longest shared run 12 bytes, 8-instruction
sequences none outside the exceptions, strings none, closest glyph 4 pixels;
pass. Shared 4- and 6-instruction sequences: 58 and 18.

## Xenix installed from write-protected floppies

`scripts/xenix.sh` copied read-only images as they were, so Xenix could not
write on its Boot floppy, and `hdinit` left a hard disk that did not start,
while `install` reported success. The copies are writable now.

## Two diagnostic disks that do not start

Not emulator faults: `238_sonytest` is a Twiggy image, and
`lisa_peripherals_test` jumps into the ROM at an address that fits another
version ($FE1D0E).

## Still open

- Contrast, in lisarun and ROM S.
- LisaTest on the Macintosh XL has not been tried.
- What the real ROMs do for jump-table entries nothing calls ($8C, $98, $A4,
  $A8, $AC, $C4); ROM S returns.
