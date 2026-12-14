# Cold-formatting a hard disk: the OS source path (roadmap step 586)

What the Lisa OS does when it initializes a new or erased ProFile or Widget
("Initialize" in the Office System installer, the Workshop's FILE-MGR,
Preferences), read from the CHM Lisa OS 3.1 source (read locally, never
committed; paths under `LISA_OS/OS/`), and what lisarun needs for it.
[C] = read in the source, [M] = measured in lisarun.

## The call chain

1. `FS_Utilities` (`SOURCE-FSINIT2`) `newv` checks that the device is block
   structured and not mounted, then calls `NEWVOLUME(device, pages,
   sfiles, name, password)` (`source-fsinit`) [C].
2. `NEWVOLUME` makes a 256-page memory data segment, clears it, and asks the
   driver to format: `pdev_control(ecode, device, dskformat)` (function
   code 4, `source-DRIVERDEFS`) [C].
3. The ProFile/Widget driver (`source-PROFILE`, `PRODRIVER`, case
   `dskformat`) [C]:
   - on a **Widget** it first runs `NONIO_REQ(Formatcmd)`, the assembler
     state machine `FMTCMD` in `SOURCE-PROFILEASM` (states S60-S64): the
     Widget diagnostic command `$12 $0D` reads the spare table (512 bytes),
     and the driver checks two things in it: the format interleave at byte 9
     must be 1 and the soft interleave map at byte 454 must start
     `$000C0511` (5:1). Anything else is `FMTERR` = 618, "Widget disk is in
     wrong format". The write-spare-table states S62/S63 (`$16 $0E` with the
     fence `$F0783C1E`) exist but are skipped: the code returns after the
     check ("should be removed when adjustment of interleave is
     implemented"). So the OS never changes a Widget's format; it only
     refuses a Widget formatted otherwise;
   - for both, it then returns `-684` (`W_FORMAT`): "disk needs to have
     zero's written to it". A ProFile has no format command at all.
4. Back in `NEWVOLUME`, `ecode = W_FORMAT` makes it write **every block** of
   the volume, 256 pages a request, each with a page label of a free page:
   volume 0, `fileid` 0 (`FREE_SNUM`), version 0, `dataused` 0, links
   `redlight` (the driver puts the real block numbers in) [C].
5. Then the file system is laid down on the zeroed disk: the MDDF at page 0
   (`MDDF_HOME`) with its backup at page 270 (`MDDF_BACKUP`), the allocation
   bit map from page 1 (`BMAP_HOME`), the s-file list, the catalog; the
   minimum volume is 280 pages (`MIN_VOLSIZE`) [C].
6. The boot track is written by `wrbt`/`tbt_copy` when the installer makes
   the disk a startup disk; until then block 0's header is not the boot
   pattern `$AAAA`, and the boot ROM stops with error 84 (`BADHDR`,
   RM248.B `PROBOOT`) on it - see `tests/golden/rom-h-2-10-widget-error-84.session`.

## What lisarun must do for it, and does

- A new hard disk image is all zeros: every page label reads as a free page
  of volume 0, which is what step 4 writes anyway [M: `profile.pas` Open on a
  missing file].
- The Widget's spare table (`profile.pas`, the `$12 $0D` reply) has format
  interleave 1 at byte 9 and `$000C0511` at byte 454, so the `FMTCMD` check
  passes and the OS goes on to step 4; without them every Widget
  initialize would fail with 618 [M: `pascal/tests/hdtest.pas`; the Office
  System and Xenix install onto a blank Widget, `scripts/check-models.sh`,
  `scripts/xenix.sh WIDGET=1`].
- The write-spare-table command `$16 $0E` is not used by the OS, so it is not
  needed [C].
- Measured on `build/office-hd.img` after `scripts/install-office.sh` onto a
  blank 5 MB ProFile: 9,721 of its 9,728 blocks have a non-zero page label,
  so step 4 did write the whole disk, and block 0's header starts
  `0000 0024 AAAA` (the boot pattern) once the boot track is written [M].

## Open

- The Widget's own low-level format (its diagnostic firmware's format
  command, used by Apple's service tools, not by the OS) is not modelled.
- Sparing: `dcontrol` 21 sets the sparing threshold (3 or 11) and write
  verification; lisarun's drives never fail a block, so nothing is spared.
