# Running lisarun on macOS and Linux

`lisarun` is the emulator: one Free Pascal program with an SDL2 window.
It needs Free Pascal 3.2 to build and the SDL2 library at run time (it
loads SDL2 itself, so it builds without it; only `--window` needs it).
The Python package (`pip install .`, the `lisa-emu` command) is the
reference core and its tools, used by the tests; it is not needed to run
the emulator.

## macOS

Intel or Apple silicon, macOS 12 or later, with Homebrew:

```
brew install fpc sdl2
git clone https://github.com/telperion2025/lisa.git
cd lisa
make build/lisarun
build/lisarun --window --model 2/5           # ROM H's start-up screen
```

lisarun looks for SDL2 in `$LISA_SDL2`, then Homebrew's
`/opt/homebrew/lib` and `/usr/local/lib`, MacPorts and the SDL2
framework. Closing the window, or Shut Down in the Lisa's software, ends
it; F10 or the right mouse button opens lisarun's own menu (disks and
settings, docs/settings.md).

## Linux

Debian, Ubuntu or Raspberry Pi OS (on Fedora: `dnf install fpc SDL2`):

```
sudo apt install fpc libsdl2-2.0-0 python3 make
git clone https://github.com/telperion2025/lisa.git
cd lisa
make build/lisarun
build/lisarun --window --model 2/5
```

Without a desktop, lisarun runs headless (no `--window`): `--steps`,
`--input` scripts and `--screen FILE.pbm` are how the regression scripts
drive it, and `--debug` gives a command line to step and stop it.

## Disk images

The ROMs are in the repository (images/roms). The Lisa's software is not:
put the TOSEC Apple Lisa set's zip, `Apple_Lisa_TOSEC_2012_04_23.zip`, in
`images/disks`, and the bitsavers Lisa disk images (bits/Apple/Lisa) in
`~/mirrors/bitsavers-lisa/bits` or the folders the scripts name
(`scripts/fetch-resources.sh` and `scripts/mirror-bitsavers-lisa.sh`
fetch them where the network allows). Then:

```
python3 -I scripts/unpack-tosec.py                        # the TOSEC zip's diskettes, to build/disks/tosec
build/lisarun --hd build/office-hd.img --install office   # the Office System 3.0, about a minute
build/lisarun --window --hd build/office-hd.img           # start it up
```

`make test` runs the test suite (it needs `python3 -m pip install pytest`, and the TOSEC zip in `images/disks` for the disk tests); `make check` runs the tests that need no disk images.

## Saving the machine, checks and timing

- `--save-state FILE` saves the whole machine (CPU, memory, MMU, I/O
  board, disk controller, ProFile, serial ports, the disks' contents) at
  the end of the run; `--load-state FILE` starts from one instead of
  power-on. Give the same disks and `--hd` as when it was saved. The
  debugger's `save` and `load` commands do the same at any point.
- `--floppy-timing drive` makes floppy commands take as long as on the
  real drive (motor, steps, settling, rotation); the default, `fast`,
  keeps boots quick. See docs/research/hardware-notes.md, section 6a.
- `--reloc-check` watches the MMU registers and reports whether every
  process's memory map stays inside the RAM fitted
  (`scripts/check-relocation.sh`).
- Golden sessions (`tests/golden/*.session`, `scripts/check-golden.sh`)
  replay a run with its input and compare the screens at named points
  with recorded ones; `scripts/golden-session.py record` makes new ones.
- `scripts/frame-zero-profile.py` and `scripts/desktop-latency.py`
  measure the start-up to the boot ROM's first screen and how quickly
  the Office System's desktop answers the mouse.
- `scripts/hd-image.py` converts a hard disk image between lisarun's raw
  form and LisaEm's DC42 form; lisarun opens either.
- `scripts/lisaem-compare.sh NAME STEPS --hd FILE | --floppy FILE` runs
  one start-up in lisarun and in a local LisaEm build and compares the
  MMU context and PC of every instruction (`scripts/lisaem-diff.py`).
  It needs LisaEm built with the PC-only trace described in
  docs/worklog/2026-12-14-sixty-loose-ends.md, and Xvfb.
- `scripts/check-granny-smith.sh` starts the Office System in
  granny-smith from the same ROM and ProFile image and compares its
  desktop with lisarun's.
