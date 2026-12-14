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
build/lisarun --hd build/office-hd.img --install office   # the Office System 3.0, about a minute
build/lisarun --window --hd build/office-hd.img           # start it up
```

`make test` runs the test suite (it needs `python3 -m pip install pytest`, and the TOSEC zip in `images/disks` for the disk tests); `make check` runs the tests that need no disk images.
