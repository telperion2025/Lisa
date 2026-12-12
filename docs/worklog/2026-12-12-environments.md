# 2026-12-12: the Office System and the Workshop on one hard disk

Roadmap step 593 (Desktop: Environments window), 789 of 1024.

## How the real Lisa did it

The Office System and the Workshop are two shells on the same Lisa OS,
and both could be installed on one hard disk. At start-up the
**Environments window** listed the shells on the start-up disk, with
Restart, Power Off, Set Default, No Default and Start. It is
SYSTEM.SHELL, "the Selector Shell" in the OS source [C, OS SOURCE
APEW/APEW-SHELL.TEXT]:

- shells are found because they are on the boot disk and their names
  start with `shell.` (SHELL.Office System, SHELL.Workshop);
- the default is kept in SYSTEM.SHELL's own file label (Set Default
  writes the shell's name there, No Default writes an empty name);
- with a default, or with only one shell, that shell starts at once; a
  key held down at start-up brings up the window instead;
- when a shell ends it can ask for another: the Workshop's Quit menu
  offers `Workshop_shell, Another_shell, Reboot, Power_off`, and
  Another_shell goes back to the Environments window.

The Workshop's editor is not a separate start-up: E at the Workshop's
command line starts it, and Exit Editor returns to the command line.

To get both on one disk, install one and then run the other's installer
on the same disk and answer **Don't Erase** to "Do you want the disk
erased?".

## Did it already work?

Yes. lisarun needed no change to the machine for this: the Office System
3.0 was installed onto a ProFile (scripts/install-office.sh), then the
Workshop 3.0's installer was run on the same image and given Don't Erase.
The next start-up put up the Environments window with both, and every
part of it worked as above: choosing, Set Default (and its alert),
Start, the editor started from the Workshop and exited back to it, Quit
and Another_shell back to the window, the Office System from there,
Power Off, and the default starting on its own at the next start-up.

What was missing was an easy way to make such a disk: before this, it
took two scripts and a hand-made input script for Don't Erase.

## What was added

- **`lisarun --install office|workshop|office+workshop`**
  (`pascal/src/hdinstall.pas`): runs Apple's installers onto `--hd`,
  clicking as a person would. Each system starts the Lisa afresh from its
  disk 1 (lisarun starts itself again for the next one). A missing or
  all-zero image is erased and initialized (Erase, Don't Share); one with
  a system on it gets Don't Erase, so `--install workshop` on an Office
  System disk adds the Workshop, and `--install office` on a Workshop disk
  adds the Office System. Each install ends with OK, Finished and Off, so
  the hard disk is left clean. The diskettes are found by name in
  `--install-disks DIR` (default the `disk-folder` setting, else
  `build/disks`): TOSEC names, bitsavers names or `office-N.image` /
  `workshop-N.image`. Installs run at turbo speed; both take about a
  minute here.
- **The window's Disks page**, while the Lisa is off: *New hard disk:
  Office System and Workshop*, *New hard disk: Office System*, *New hard
  disk: Workshop*, *Add the Workshop to this hard disk* and *Add the
  Office System to this hard disk*. Each checks that the diskettes are in
  the disk folder (or build/disks) first and says which are missing; then
  lisarun starts again, the installers run in the window, and the Lisa
  starts up from the new disk at the Environments window
  ([menu](2026-12-12-environments-menu.png),
  [installing](2026-12-12-environments-window-installing.png),
  [done](2026-12-12-environments-window-done.png)).
- Input scripts take file names with spaces (`insert`, `screen`), and
  can be made in memory (`TInputScript.LoadFromStrings`).

## Checked

`scripts/check-environments.sh` (about 3 minutes; `MODEL=2/10` for the
Widget):

1. `lisarun --install office+workshop` onto a new ProFile; the Workshop
   is installed with Don't Erase.
2. Start-up: the Environments window lists both
   ([screen](2026-12-12-environments-window.png)). Workshop, Set Default
   ([alert](2026-12-12-environments-set-default.png)), Start: the
   Workshop ([screen](2026-12-12-environments-workshop.png)).
3. E: the editor ([screen](2026-12-12-environments-editor.png)); Exit
   Editor: back at the Workshop's command line.
4. Quit, Y, Another_shell: the Environments window again, the Workshop
   now chosen ([screen](2026-12-12-environments-back.png)). Office System,
   Start: the desktop ([screen](2026-12-12-environments-office.png)),
   then Off.
5. Start-up again: the Workshop starts on its own, as the default
   ([screen](2026-12-12-environments-default.png)).

Also run by hand: `--model 2/10 --install office+workshop` onto the
Widget, and `--install office` onto a Workshop-only ProFile; both start
up at the Environments window with both shells. In the window under
Xvfb, *New hard disk: Office System and Workshop* ran both installers on
screen and started up at the Environments window; Workshop and Start
there gave the Workshop.

`make swaptest`: 85 checks, 24 of them new (the install list, finding
diskettes by each naming, a missing disk named, blank and used hard
disks, the scripts made for each case and loaded back).

## Not done

- The Lisa 1 (Office System 1.0 on Twiggies, whose own Environments
  window appears on its ProFile) and the Macintosh XL's ROM 3A are not
  offered: `--install` refuses them.
- MacWorks is not one of the installable systems; on a real Lisa it
  shared the disk by its own partition (the installers' Share / Don't
  Share question), which `--install` always answers Don't Share.
- The diskettes must be unpacked images; the TOSEC zip is unpacked by
  the scripts (install-office.sh, install-workshop.sh,
  check-environments.sh) into build/disks.
