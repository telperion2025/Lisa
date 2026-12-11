# 2026-12-11: Workshop disks 2-9, assembler model gating, the KAT suite through the MMU, ROMs C and D

The four steps left open after the M1 trace/address-error work and the
releases roadmap. Three are done; the fourth (Lisa 1 ROM variant 4) needs
a dump that does not exist yet.

## Workshop disks 2-9 (steps 632-638, and 631)

Only disk 1 of the Workshop 3.0 set starts up a Lisa; disks 2-9 are
volumes the running Workshop reads. `scripts/check-workshop-disks.sh`
takes the ProFile `install-workshop.sh` made, and for each disk starts a
copy of it up from the hard disk (boot ROM, `--no-forcing`), inserts the
diskette at the Workshop command line, and runs FILE-MGR Online and then
List `-#13-=` (the lower drive), paging with SPACE.

![Online with disk 9 in the drive](2026-12-11-workshop-disk9-online.png)

![List of disk 7, first page](2026-12-11-workshop-disk7-list.png)

The screens are read back as text by `scripts/screen-text.py`: the
Workshop console is a fixed 8 x 10 cell grid, and each cell's 80 pixels
are looked up in `scripts/workshop-font.txt` (71 glyphs, learnt with
`--learn` from screens transcribed by hand, the names checked against
the disk images). A check passes when Online shows `#13 LOWER Workshop
Pascal N 3.0` of 772 blocks, every listed name is in the disk image's
own bytes (names cut at 24 characters end in an ellipsis and are matched
by prefix), the listing's blocks free agrees with Online's, and the only
error is Online's lookup of the absent `#11`.

| Disk | Files listed | Blocks free | Pages |
|---:|---:|---:|---:|
| 2 | 10 | 37 | 1 |
| 3 | 7 | 24 | 1 |
| 4 | 5 | 8 | 1 |
| 5 | 13 | 15 | 1 |
| 6 | 9 | 112 | 1 |
| 7 | 40 | 11 | 2 |
| 8 | 3 | 87 | 1 |
| 9 | 43 | 13 | 2 |

All eight runs together take about 15 seconds. The images are the
bitsavers `workshop_3.0` set; their MD5s match docs/checksums.md.

## Assembler model gating (step 206)

`Asm68k()` with no model still accepts the whole 68000 family, as the KAT
files assume. A named model is now strict, `Asm68k("68000")` included
(it used to be as permissive as the default). Besides the opcode table,
the gate now covers MOVE from CCR (68010), Bcc.L/BSR.L, LINK.L and CHK.L,
scaled index and memory indirect addressing (68020), and FPU instructions
(a 68881 needs the 68020's coprocessor interface).

`tests/test_m1_asm_model_gate.py`: 32 newer forms are each rejected on a
68000 and 68008 and accepted from the model that added them on; 24 plain
68000 forms assemble to the same bytes on every model; the error names
the CPU needed.

## The KAT suite through the MMU (steps 248, 249, 383, 384)

`tests/test_m1_kat_through_mmu.py` runs the 130 CPU known-answer tests
(test_m1_kat*, cpu, exceptions, aline, addq, a7 byte, m2_cpu_fixes) three
ways with their own assertions unchanged:

- flat, as written;
- identity: every access through a LisaMMU (setup off) whose 128
  segments map logical = physical in all four contexts;
- scrambled: the segments the test's memory covers sit at shuffled,
  512-byte-aligned origins in a 2 MB RAM filled with $A5, every other
  segment invalid. The test's bytearray is the logical view, copied into
  the windows before each run and back after.

All pass. Every scrambled run's memory equals the flat run's byte for
byte, and after every run the RAM outside the windows is still all $A5.
As a control, copying the code 512 bytes off from where the map points
makes 15 tests fail.

`make test` is green: cputest (the Pascal core against Musashi, plain and
traced/odd, and cpuexc), the device tests, and the Python suite, 264
passed and 6 skipped. `cputest` now depends on `build/cpuexc`, which it
runs; from a clean tree it used to stop there.

## Lisa 1 ROM variant 4 (step 782): still open

Variants 1-3 are ROMs H, B and F. The fourth needs boot ROM C or D, and
both dumps in `images/roms/lisa` are bad. Each ROM checks itself at
power-on (ROM D at $FE0194: add each word and rotate left one bit, add
the last word unrotated, the sum must be 0). B, F and H sum to 0; C sums
to $564E and D to $F3C7 (`tests/test_m5_boot_rom_checksums.py`). The D
dump halts in the ROM's own checksum-failure loop at $FE00C8.

No good dump could be found: MAME's `lisa.cpp` lists boot ROMs C and D as
`NO_DUMP`, and a GitHub code search turns up only copies of that driver.
Patching the bytes until the sum comes out 0 would be guessing (a single
changed word can always be found), so the step stays open until someone
dumps a real C or D pair.

Later the same day the step was dropped from the roadmap at Andrew's
request: the Lisa 1 now has three ROM variant steps (H, B and F). The
roadmap stays at 1024 steps, with one more Process bite in its place.
