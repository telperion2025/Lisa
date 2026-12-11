# 2026-12-11: settings and disk swapping in the window (M8)

Roadmap: 28 steps ticked, 741 to 769 of 1024 (M8-Settings 16 of 18,
M8-Disks 12 of 16). User guide: [docs/settings.md](../settings.md).

## What was built

- **Settings file** (`pascal/src/settings.pas`): plain text `key = value`,
  23 keys, each with its default, its choices and whether it needs a new
  start-up. `lisarun --settings FILE` reads it, flags override it,
  `--print-settings` shows the result. With `--window` the file beside the
  hard disk (`HD.settings`) or `lisa.settings` is used by default.
- **The window's menu** (`pascal/src/winmenu.pas`, drawn into its own ARGB
  texture over the screen with a public domain 8x8 font, so it looks the
  same on macOS, Linux, Windows and BSD; SDL2 has no widgets or file
  dialog). F10 or the right button opens it. Disks page: each drive's disk,
  Insert (a file browser with type-ahead), Eject, Pull out, Write protect,
  new blank 400K and 800K disks, the hard disk (changes only while the Lisa
  is off). Settings page: every setting; choices step with Return, Left and
  Right; files use the browser; each change is saved at once and the ones
  that wait for a new start-up are starred; Reset to defaults keeps the
  disks.
- **Keys and drops**: F8 insert, F9 eject (a Lisa 1 Twiggy's button,
  `PressButton`, which the OS answers by ejecting [C, OS source-twiggy
  TWIG_INT]; on a Lisa 2 the Sony drive has no button [C, OS SOURCE-SONY],
  so F9 pulls the disk out, after a second press), a file dropped on the
  window goes in the drive.
- **Floppies saved**: `TFloppyController.OnEject` fires on the OS's
  unclamp and on a pull; `TLisaMachine.SaveDisk` writes a changed image
  back (DC42 checksums recomputed, raw stays raw, through a temporary
  file). On in the window, `--save-floppies` without it. A read-only (or
  locked) file goes in write-protected; writes and formats then fail with
  error 20 [C, RM248.E WRPERR].
- **Power off**: when the OS turns the power off the window stays open with
  the menu; Start up again (or F12) saves the settings with the disks now
  in the drives and starts lisarun again (exec on Unix). With no floppy,
  the boot forcing now starts the hard disk.
- **Keyboard**: `--keyboard us|uk|de|fr` sets the COPS keyboard id [C, LIBHW
  LEGENDS: $BF Final US, $AF UK, $AE German, $AD French]; changed in the
  window, the COPS sends the reset code and the new id as a newly plugged
  keyboard does. The ISO key beside left Shift is the European layout's
  extra key, $43.
- **Title**: the model, each drive's image name, "[disk busy]" while the
  controller reads or writes, and a message for a few seconds after a key
  or a drop.

## Checked

`make swaptest` (pascal/tests/swaptest.pas): 61 checks: the settings file
round trip, errors with line numbers, choices, keyboard ids; blank 400K and
800K DC42 images; a write saved when the Lisa unclamps and not before; a
swap; a pull; write protect (error 20, never saved); a read-only file (run
as an ordinary user; skipped as root); a raw .dsk; SaveFloppies off leaves
files alone; the Twiggy eject buttons (IST bits 1 and 5, only with the
drive's interrupts on) and none on the Sony drive.

`make swapcheck` (scripts/check-disk-swap.sh, 45 s, in `make test`): a
flag overrides the settings file; the Office System 3.0 installed headless
by swapping its five disks with `--save-floppies`, then OK, Finished, Off;
all five disks were written by the installer and saved back with good
checksums; the hard disk then starts up on its own and turns off.

In the window, under Xvfb, driven with xdotool through the window's own
menu (no input script):

- The Office System 3.0 installed onto a new ProFile by swapping disks
  2, 3, 4, 5 and 1 with F8 and the file browser as the installer ejected
  each. Off, then Start up again: the Office System desktop from the hard
  disk ([screen](2026-12-11-window-office-installed.png)).
- A new blank 400K disk from the Disks page: the Office System found it
  not in its format, Initialize made it a Diskette on the desktop, and
  Housekeeping, Eject Micro Diskette saved the initialized image to its
  file ([before](2026-12-11-window-blank-disk.png),
  [after](2026-12-11-window-blank-initialized.png)).
- The Workshop 3.0 installed from its disks 1-6, swapped through the menu;
  Start up again gave the Workshop shell from the hard disk; disks 7, 8 and
  9 were then put in through the menu, FILE-MGR Online showed each as
  Workshop Pascal N 3.0 on #13, and Unmount #13 ejected each
  ([screens](2026-12-11-window-workshop-disks-7-9.png)).
- MacWorks Plus: the 400K boot disk loaded and ejected, and the 800K
  installer disk put in through the menu brought up its Finder
  ([screen](2026-12-11-window-macworks-plus-installer.png)). The install
  itself was not finished in the window (see below).
- The Speed setting changed live from turbo to lisa; it was saved to the
  settings file at once.

Menu screens: [Disks](2026-12-11-window-disks-page.png),
[Settings](2026-12-11-window-settings-page.png),
[file browser](2026-12-11-window-file-browser.png),
[the Lisa off](2026-12-11-window-lisa-off.png).

## Found on the way

- Pulling a disk out while the Workshop had it mounted, then putting in
  another, let the OS write the first disk's catalog onto the second when
  it was unmounted (Workshop disk 9 then showed as disk 7). That is what a
  real Lisa would do with a paper clip; hence the second F9 press and the
  warnings in the menu. Ejecting through the software (Unmount, or
  Housekeeping Eject) is safe: disks 7-9 were left byte for byte as they
  were.
- At turbo speed (about 20 times a Lisa) a host key held for 100 ms is two
  seconds of Lisa time, long enough for the OS to repeat it, and a host
  double-click is too slow for MacWorks. Typing should be done at lisa
  speed. Not fixed here.

## Not done (steps left open)

- 856 serial ports on a pty, TCP or a file; 857 printing straight to PDF
  or PNG (the printer file holds ImageWriter codes).
- 867 drag onto the window: handled (SDL_DROPFILE, the same path as the
  menu's Insert), but a file could not be dragged onto the window here;
  wants a check on the Mac.
- 868 Twiggy swaps in both drives on a Lisa 1 in the window (the buttons
  and drives are unit-tested; no Twiggy disk set was run in the window).
- 871 the MacWorks Plus install in the window (the swap works; the rest is
  MacWorks's own clicking, which turbo speed made unreliable under xdotool).
- 878 Duplicate on a blank disk (Initialize was checked).
