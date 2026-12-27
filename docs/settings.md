# Settings and disk swapping in lisarun's window

M8 (roadmap steps 846-879). `lisarun --window` has its own menu, drawn over
the Lisa's screen, for the floppy and hard disks and for the machine's
settings. It works the same on every host: it is drawn by lisarun with SDL2,
not by the host's toolkit.

## Opening the menu

| Key or action | What it does |
|---|---|
| F10, or the right mouse button | open or close the menu |
| F8 | insert a disk: the file browser for the floppy drive |
| F9 | eject. On a Lisa 1, the Twiggy drive's eject button (Shift-F9 the lower drive): the OS puts the disk's files away and ejects it. The Lisa 2's Sony drive has no button [C, OS SOURCE-SONY: "SONY has no button"], so F9 pulls the disk out, as a paper clip in the eject hole does; it asks for a second press within 3 seconds |
| drop an image file on the window | insert it (the default drive; on a Lisa 1, the lower drive if the upper one is full) |
| F11 | full screen, and back (also **Full screen** on the Settings page) |
| F12 | the Lisa's power button (as before) |

The left button is the Lisa's one mouse button. While the menu is open the
keyboard and mouse go to it, not to the Lisa, and the host's pointer shows.
In the menu: Up and Down choose, Return or a click acts, Left and Right (or
a right-click) step a setting back and on, Tab changes page (Disks,
Settings, Help), Page Up and Page Down scroll, a letter or digit jumps to
the next item starting with it, and Escape goes back or closes it. The
**Help** page has the keys, including which PC and Mac keys are the
Lisa's Apple, Option, Clear and Enter keys.

Messages (a disk inserted, an error) show at the foot of the menu, and
when the menu is shut, for a few seconds in a box at the foot of the
window and in its title. When the window opens, a box says where the menu
is; if the Lisa has no disks at all it says how to give it one.

## Starting lisarun

`lisarun` with no arguments (or opened from a file manager) opens the
window, as `lisarun --window`. lisarun finds its ROMs in
`images/roms/lisa` in the current folder, else beside itself (in its own
folder, the one above it, as for `build/lisarun`, or a Mac app's
Resources), so it can be started from any folder.

## The Disks page

For each floppy drive: the disk in it (its file name, `[write-protected]`,
`[changed]` once the Lisa has written to it), then

- **Insert a disk...**: a file browser. Folders open with a click or
  Return; `..` goes up. It starts in the folder of the last disk inserted
  (kept as `disk-folder`).
- **Eject (the drive's button)**: Lisa 1 only.
- **Pull the disk out**: takes it out at once. Do this only when the Lisa is
  not using the disk: the OS keeps parts of a mounted disk in memory and
  writes them back later, so a disk pulled out while mounted can be damaged,
  and the next disk put in that drive can be written with the first one's
  catalog. Eject from the Lisa's own software first (Housekeeping, Eject
  Micro Diskette in the Office System; FILE-MGR `?`, Unmount `#13` in the
  Workshop).
- **Write protect**: the disk's write-protect tab. The controller then
  refuses writes and formats with error 20 [C, RM248.E WRPERR, new
  firmware].
- **New blank 400K disk** / **New blank 800K disk**: an empty DC42 image
  (`blank-400K-1.dc42` and so on) in the disk folder, inserted if the drive
  is empty; the Office System offers to initialize it. An 800K disk needs
  the 800K drive (`floppy = 800K`).

The hard disk changes only while the Lisa is off (**Choose another hard
disk...**, **New blank hard disk**); while it runs these items say so.
The exception is a Lisa with nothing on its disks (no floppy, and no hard
disk or a blank one, as a new machine in the Mac app has), which has
nothing to lose: then these items, and the installs below,
start the Lisa up again at once with the new hard disk.

### Installing the Office System and the Workshop

While the Lisa is off (or has nothing on its disks), the Disks page can also build a hard disk by
running Apple's installers, as a person would at the Lisa:

- **New hard disk: Office System and Workshop**: both on one new disk.
  At start-up the Lisa's Environments window lists both; choose one and
  Start, or Set Default to have it start on its own.
- **New hard disk: Office System** / **New hard disk: Workshop**.
- **Add the Workshop to this hard disk** / **Add the Office System to
  this hard disk**: the installer's Don't Erase, so what is on the disk
  stays.

The diskettes are looked for in the disk folder (`disk-folder`), and
the folders in it, else in `build/disks`: the Office System 3.0's five
and the Workshop 3.0's disks 1-6, by their TOSEC or bitsavers names, the names
`scripts/unpack-tosec.py` gives them, or as `office-N.image` and
`workshop-N.image`. If any is missing the menu says
which. lisarun then starts again, the installers run in the window at
turbo speed (about a minute each), and the Lisa starts up from the new
disk. `lisarun --install office+workshop --hd FILE [--install-disks DIR]`
does the same without the window. Details:
[worklog](worklog/2026-12-12-environments.md).

### Saving floppies

The Lisa's writes to a floppy are saved to the image file when the disk
leaves the drive (the OS ejects it, or it is pulled out), when the OS turns
the power off, and when lisarun ends. A DC42 image is written back as DC42
with its checksums recomputed; a raw image (`.image`, `.dsk` with no
header) stays raw. The file is written to a temporary name first and then
renamed over the old one.

A read-only file (or one locked in the macOS Finder) goes in
write-protected, and is never written. This is the default in the window
(`save-floppies = on`); without `--window` the writes stay in memory as
before, unless `--save-floppies` is given, so scripted runs leave their
images alone.

## The Settings page

Every setting in the table below, in groups (Machine; Disks; Speed,
screen and sound; Printer and serial ports; Other), with its value in
words: the model `2/5` shows as Lisa 2/5, `speed = lisa` as a real Lisa's,
`port-b = pty` as a host terminal, and so on (the settings file keeps the
short form). Settings marked `*` take
effect when the Lisa starts up again; the rest apply at once. Each change is
saved to the settings file straight away. **Reset to defaults** puts every
setting back except the disk and file names.

When the OS turns the power off (Shut Down in the Office System, or F12),
the window stays open with the menu: **Start up again** (or F12) starts
lisarun again with the saved settings and the disks that are in the drives;
**Quit**, or closing the window, ends it. With no floppy in the drive, the
start-up goes to the hard disk.

## The settings file

Plain text, one setting a line:

```
# lines starting with # are comments
model = 2/10
ram = 2M
hd = /Users/me/Lisa/office-hd.img
speed = lisa
```

Spaces round the key and the value are ignored; keys are lower case; an
empty value means none. A line lisarun cannot take (an unknown key, a value
not allowed) is reported, on standard error and in the window's menu, and
that setting keeps its default; the rest of the file still loads.

`lisarun --settings FILE` reads it. With `--window` and no `--settings`,
lisarun uses `HD.settings` beside the hard disk (`--hd HD`), else
`lisa.settings` in the current folder if it is there, else the user's
own `~/.config/lisarun/lisa.settings`. Flags on the command
line override the file. The window saves the settings it is running with,
flags included, to the same file. `lisarun --print-settings` prints the
settings a run would use and stops.

| Key | Values | Default | Flag | Applies |
|---|---|---|---|---|
| `model` | `default`, `lisa1`, `2/5`, `2/10`, `macxl` | `default` (lisarun's own machine) | `--model`, `--lisa1` | start-up |
| `ram` | `512K`, `1M`, `1.5M`, `2M` | `1M` | `--ram` | start-up |
| `boot-rom` | `model`, `B`, `C`, `D`, `F`, `H`, `3A` | `model` | `--boot-rom`, `--macxl` | start-up |
| `io-rom` | `model`, `D`, `E`, `F` (the Lisa 1 Twiggy ROM's revision) | `model` | `--io-rom` | start-up |
| `floppy` | `400K`, `800K` (a Lisa 1 always has two Twiggies) | `400K` | `--double-sided` | start-up |
| `disk` | a floppy image (the upper drive on a Lisa 1) | none | `--disk` | start-up |
| `disk2` | a Lisa 1's lower drive | none | `--disk2` | start-up |
| `hd` | the hard disk image (made blank if missing) | none | `--hd` | start-up |
| `card-hd` | a ProFile on a Dual Parallel Port card | none | `--card-hd` | start-up |
| `card-slot` | `1`, `2`, `3` | `1` | `--card-slot` | start-up |
| `card-port` | `upper`, `lower` | `upper` | `--card-port` | start-up |
| `pram` | the parameter memory file | none | `--pram` | start-up |
| `speed` | `lisa`, `turbo`, `cycles` | `lisa` (`turbo` without `--window`) | `--speed` | now |
| `scale` | `1`-`4` (1 = 720x546) | `1` | `--scale` | now |
| `pixels` | `lisa` (2:3 dots, as the Lisa's screen), `square` | `lisa` | | now |
| `sound` | `on`, `off` | `on` | `--no-audio` | now |
| `volume` | `0`-`100` in tens | `100` | | now |
| `printer` | an ImageWriter on serial port A: a file for the codes it is sent, or `FILE.png` / `FILE.pdf` for the printed pages; `off` or empty for none | none | `--printer` | start-up |
| `port-a` | what is plugged into serial port A: `off`, `modem`, `tcp:HOST:PORT`, `exec:COMMAND`, `pty[:LINK]`, `file:PATH` or `loop` (not with `printer`) | none | `--port-a` | start-up |
| `port-b` | the same for serial port B, the one terminal programs use; the menu steps through none, `modem`, `pty` and `loop` | none | `--port-b` | start-up |
| `serial-speed` | `lisa` (characters take as long as at the real baud rate), `turbo` (about 22,700 characters a second, whatever the baud rate) | `lisa` | `--serial-speed` | now |
| `clock` | `host`, `fixed`, `YYYY-MM-DD[THH:MM]` (1980-1995) | `host` | `--fixed-clock`, `--clock` | start-up |
| `keyboard` | `us`, `uk`, `de`, `fr` | `us` | `--keyboard` | now |
| `serial-number` | `0`-`99999999` | `1234567` | `--serial` | start-up |
| `save-floppies` | `on`, `off` | `on` | `--save-floppies` | now |
| `disk-folder` | where Insert a disk starts, and where new disks are made | the last disk's folder (else the hard disk's, else the current folder; `~/Lisa` when that is `/`, as when opened from the Finder) | | now |

The Settings page shows the CRC-32 of the boot ROM files (hi and lo) and of
the I/O board's floppy controller ROM file for the model chosen. lisarun
models the floppy controller in code, so the I/O ROM file is shown for
comparison with a real board; only its revision (the id the boot ROM reads)
changes what the Lisa sees.

### Keyboard

`keyboard` is the keyboard the Lisa is told it has: the COPS sends its id at
power-on and when a keyboard is plugged in, and LibHW picks the legends from
it [C, LIBHW LEGENDS, Keyboard Identification]: `$BF` Final US, `$AF` UK,
`$AE` German, `$AD` French (Keytronics, the European layout for the last
three). Changing it in the window plugs in the new keyboard: the COPS sends
the reset code and the new id, so the OS switches at once. Host keys are
still taken by position; the key beside the left Shift on an ISO keyboard is
the European layout's extra key (keycode `$43`).

### Serial ports

What a port can have plugged into it (`seriallink.pas`):

| Value | What it is |
|---|---|
| `off` (or empty) | nothing: a port with no cable |
| `modem` | a Hayes modem that dials over the internet: `ATDT host[:port]` telnet, `ATDS user@host` ssh |
| `tcp:HOST:PORT` | a null-modem cable to a TCP port |
| `exec:COMMAND` | a null-modem cable to COMMAND, run in a pseudo-terminal |
| `pty` or `pty:LINK` | a host pseudo-terminal, as if the port were a serial device on the host. lisarun prints its name at start-up (`serial port B: pseudo-terminal /dev/ttys004 (/tmp/lisa-b)`), and with `LINK` makes a symbolic link to it, so `screen /tmp/lisa-b 9600`, `minicom -p /tmp/lisa-b` or `cu -l /tmp/lisa-b` talks to the Lisa. The line is raw: bytes go both ways unchanged |
| `file:PATH` | a cable to a file: what the Lisa sends is saved to PATH |
| `loop` | a loopback plug |

### Printer

`printer = FILE` puts an ImageWriter on serial port A. A plain file
name gets the codes the Lisa sends it, as before
(`scripts/imagewriter-to-png.py` draws them). A name ending `.png` gets
the printed pages, drawn as the ImageWriter would print them, as
`FILE-1.png`, `FILE-2.png` and so on; one ending `.pdf` gets them all in
one PDF, each page 8 by 11 inches (`imagewriter.pas`, checked dot for
dot against the Python script by `tests/test_m8_printer.py`). The pages
are written when lisarun ends. `off` is no printer.

## Notes

- Dragging a file onto the window is handled (SDL's drop event). It was
  checked under Xvfb with `scripts/xdnd-drop.py`: two drops started MacWorks
  XL 3.0 and then its System Disk to the Finder (step 867, see
  `docs/worklog/2026-12-13-drop-macworks-finder.png`). A check on a Mac with
  the Finder is still welcome.
- At `turbo` speed a host key held for a moment lasts many times longer in
  the Lisa's time, so the OS may repeat it, and a host double-click may be
  too slow for MacWorks. Use `lisa` speed for typing.
