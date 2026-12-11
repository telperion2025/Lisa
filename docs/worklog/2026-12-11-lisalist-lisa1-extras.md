# 2026-12-11: LisaList typing and the Lisa 1's extra diskettes

Two gaps left open by earlier sessions. Neither turned out to be an
emulator fault; both were in how the scripts drove the software. A third
problem, with master tool disks on the Lisa 1, came up and is still open.

## LisaList

**Result:** typing works. A LisaList list with two column titles and two
rows is saved, survives power-off and reopens with its contents
(`2026-12-11-lisalist-typed.png`, `2026-12-11-lisalist-reopened.png`).

**Cause:** the 2026-12-11 daily-use session clicked at 60,76 before
typing. That spot is the blank corner above the row labels ("Data Type",
"Data Format"), not a title cell, so nothing was selected and LisaList
answered "Before typing, make a selection". How LisaList takes typing:

- A new list opens with the insertion point already in the first column
  title. Tab moves to the next title.
- One click on a title selects the whole column (it inverts, with its
  data type and format). A column selection takes no typing; a second
  click in it gives an insertion point.
- After List, Show New List nothing is selected. A click in the first
  cell of the first row gives an insertion point there; Tab moves across
  the row and Return to the next row.

`scripts/check-office-daily.sh` now covers it: start-up 1 also tears off
LisaList Paper, types "Name", Tab, "Year", chooses Show New List, clicks
the first cell and types two rows, then Save & Put Away. Start-up 2
first opens the saved list (it lands over its pad, at 150,107) and puts
it away again, then goes on with LisaWrite as before. The whole check
passes: 3 start-ups, each ending with the OS turning the power off, and
the printed page drawn (about 110 seconds).

## Lisa 1: extra documents and tools diskettes

**Result:** the Office System 1.0 installer copies an extra Twiggy onto
the ProFile. With LisaWrite Master (`t046_Lisa_Write.dc42`) the ProFile
afterwards holds LisaWrite, LisaWrite Paper and LisaWrite Examples
(`2026-12-11-lisa1-extra-lisawrite.png`: 6796 blocks free out of 9690).

**Cause:** none in the emulator now. At "If you have another diskette
with documents and/or tools ... please insert it now" no click is
needed: putting the disk in the lower drive starts the copy ("The Lisa
is copying the documents and tools on "LisaWrite Master" to the
ProFile"), and the installer ejects the disk and asks again when it is
done. The same run behaves the same way on the commit that added Lisa 1
support (ca49f92) and on the one before MacWorks (8d5201f), so the "ejects
at once" seen on 2026-12-10 was not a controller fault fixed since; most
likely the disk went in at another point of the dialog. The upper drive
keeps Office System disk 1 throughout, so `insert-upper` there waits for
good.

`scripts/install-office1-lisa1.sh TWIGGY_DIR [HD_IMAGE [EXTRA ...]]`
now takes extra Twiggy images and inserts each at that prompt. It also
checks that the installer and the start-up from the ProFile each end
with the OS turning the power off, opens the ProFile's window at the
end (`build/office1-profile.pbm`) and presses the power button, so the
ProFile is left clean. With no extras it runs as before.

## Open: master tool disks on the Lisa 1

*Fixed later the same day: the emulated Lisa's serial number was 0. See
`2026-12-11-master-tool-first-copy.md`.*

LisaDraw (`t021_Lisa_Draw.dc42`) is a master tool disk. Inserted at the
same prompt, the installer asks "The Lisa is about to make the first copy
of LisaDraw ..." (`2026-12-11-lisa1-first-copy-alert.png`). After Copy:

- The OS reads the LisaDraw disk's catalog and some code from disk 1,
  then sits idle: no floppy command for 90M steps and more, the alert
  still on the screen. Moving the mouse does not wake it. It is not in
  the serial number reader: the video PROM bits (`SerialWord`) are not
  read after the click.
- The next key press or mouse click wakes it. It then writes 5 sectors
  to the LisaDraw disk (the "Protect" of each obj file with the Lisa's
  serial number; APDM-DOC DeflowerMasterTool in the 3.x source) and
  stops at once with "The complete contents of the diskette could not
  be copied" (`2026-12-11-lisa1-first-copy-stopped.png`). That event
  probably counts as the user cancelling the copy.

So something the process waits for after the alert does not arrive in
the emulator, and a real user's next action then aborts the copy. Not
found yet; leads: what Office 1.0's alert code waits on after
AskAlert/UpdateAll (an update or timer event), and whether a real Lisa 1
sends some periodic event (COPS, the Twiggy controller) that the
emulator does not. The Lisa 2's Office 3.0 path is not affected in
practice: `install-office-apps.sh` follows each Copy with more clicks,
and the tools install. The script documents that master tool disks
don't install through the Lisa 1 installer yet.

## Checks

- `scripts/check-office-daily.sh` on a fresh `build/apps-hd.img`
  (install-office.sh then install-office-apps.sh): passed.
- `scripts/install-office1-lisa1.sh ~/tw build/office1-hd.img
  ~/tw/t046_Lisa_Write.dc42`: installs, powers off, starts up from the
  ProFile with LisaWrite on it and powers off. Without extras: the same.
- No emulator source changed, so `make test` was not rerun.
