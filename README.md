# Apple Lisa Emulator

An emulator of the Apple Lisa line (Lisa 1, 1983, and Lisa 2 / Macintosh XL, 1984), running Lisa OS 3.1 and the Lisa Office System 7/7.

## Status

861 of 1024 roadmap steps done ([`docs/roadmap-1024.md`](docs/roadmap-1024.md)). The Free Pascal `lisarun` runs the Lisa Office System 3.0 and its seven applications, the Workshop, MacWorks XL and MacWorks Plus, on the Lisa 1, Lisa 2/5, Lisa 2/10 and Macintosh XL. The Office System and the Workshop can share one hard disk, with the Lisa's Environments window to choose at start-up (`lisarun --install office+workshop`, or the window's Disks page). Xenix 3.0 installs from its floppies onto a ProFile or the Widget, and compiles and runs C programs. Workshop disks 2 to 9 mount and list inside the Workshop, and the CPU test suite passes through the MMU. M1, the 68000 core and the Lisa MMU, is done apart from three review and modelling steps and the LisaEm comparison; the MMU now enforces the Lisa's read-only and I/O access codes as checked against the boot ROM and Lisa OS sources ([docs/m1-cpu-coverage.md](docs/m1-cpu-coverage.md)). The window has its own menu for swapping floppies and changing settings, kept in a plain text settings file ([docs/settings.md](docs/settings.md)). Carthage, our own Unix for the Lisa written entirely in Pascal, boots multi-user on the Lisa 2/5, 2/10 and Macintosh XL ([docs/carthage.md](docs/carthage.md)). Next come the rest of M8 (real-world use), the rest of M9, and releases (M10): the Mac app, then Linux, Windows and BSD. Design spec: [`docs/design-spec.md`](docs/design-spec.md)

## Quick start

On a Mac (`brew install fpc sdl2`) or Linux (`sudo apt install fpc libsdl2-2.0-0`):

```
make build/lisarun
build/lisarun --window --model 2/5                        # the boot ROM's start-up screen
python3 -I scripts/unpack-tosec.py                        # unpack the diskettes (TOSEC zip in images/disks) to build/disks/tosec
build/lisarun --hd build/office-hd.img --install office   # install the Office System 3.0
build/lisarun --window --hd build/office-hd.img           # and start it up
```

`build/lisarun` on its own opens the window too, from any folder. F10 (or the right mouse button) opens lisarun's menu: disks, settings and a Help page with the keys; F11 is full screen. With no disks, the menu's **New hard disk: Office System** installs the Office System from its diskette images and starts it ([docs/settings.md](docs/settings.md)); dropping a disk image on the window inserts it. Full instructions, the disk images and headless use: [docs/running.md](docs/running.md).

## The Mac app

`make app` on a Mac builds `build/Lisa.app` and a DMG: lisarun's window as an ordinary Mac application (universal, SDL2 inside), with a menu bar (File, Edit, Disks, Machine, Speed, View), a folder per machine in `~/Library/Application Support/Lisa/Machines`, and the project's own boot ROM S built in, so it starts with no Apple ROM file (Apple's can be chosen in the Machine menu). CI builds the DMG on each pull request. Guide: [docs/mac-app.md](docs/mac-app.md)

## Serial ports and a modem

`lisarun --port-b modem` puts a modem on the Lisa's serial port B that dials over the internet: `ATDT host[:port]` makes a TCP (telnet) call and `ATDS user@host` an ssh one, done by the host's ssh. `tcp:HOST:PORT`, `exec:COMMAND` (a command in a pseudo-terminal) and `loop` are the other things that can be plugged in, on either port. Switchboard (`apps/switchboard`), a VT100 terminal for the Office System that speaks telnet itself, is built for it and tested against a telnet test server (connect a Serial Cable to Serial B in Preferences first). Details: [docs/worklog/2026-12-12-switchboard.md](docs/worklog/2026-12-12-switchboard.md)

## A web browser

Wayfarer (`apps/wayfarer`) is a graphical web browser for the Office System: styled text, underlined links and dithered one-bit pictures in a Lisa window. The Lisa cannot do TLS or modern web pages, so it dials a helper on the host through the modem on port B, and the helper fetches the page over HTTPS and boils it down:

```
python3 scripts/wayfarer-helper.py      # on the host; pip3 install pillow for pictures
lisarun --port-b modem                  # then Preferences: a Serial Cable on Serial B
```

Open Wayfarer Paper, type an address or words to search for, press Return. YouTube addresses (and `yt` and words, a YouTube search) play as one-bit video in the window with the sound on the Mac (the helper needs ffmpeg and yt-dlp). Port B runs at the baud rate the Lisa sets, up to a real Lisa's 57,600; `--serial-speed turbo` is faster than any real Lisa, for larger pictures and video. `scripts/wayfarer-test.sh` loads a test page, follows a link and goes back; `scripts/wayfarer-video-test.sh` plays a test video. Details: [docs/worklog/2026-12-12-wayfarer.md](docs/worklog/2026-12-12-wayfarer.md)

## Unix

SCO Xenix 3.0 (1984) runs on the emulated Lisa 2/5 with two ProFiles and on the Lisa 2/10 Widget. With the bitsavers Xenix floppy images in `images/disks/xenix_3.0_rel1.0` (or `$XENIX_DISKS`):

```
scripts/xenix.sh install            # headless, about 5 minutes
scripts/xenix.sh start              # a window: Apple-D, Return, log in as root
WIDGET=1 scripts/xenix.sh install   # on a Lisa 2/10 instead
scripts/xenix.sh serial             # a login on serial port B and lpr printing
```

Apple is CONTROL and Clear (Num Lock on a PC keyboard) is ESCAPE. Shut down with `/etc/haltsys` before closing the window. For a second login from the host, turn on `tty0b` in `/etc/ttys` and start lisarun with `--port-b pty:LINK`, then use a terminal program such as `screen LINK 9600`. To print, link `/dev/lp` and `/dev/slp` to `/dev/tty0a` and give lisarun `--printer FILE.pdf`; `lpr` then prints there. `scripts/xenix.sh serial` does both. Details: [docs/worklog/2026-12-11-xenix.md](docs/worklog/2026-12-11-xenix.md), [docs/worklog/2026-12-13-xenix-serial-printer.md](docs/worklog/2026-12-13-xenix-serial-printer.md)

### Carthage

Carthage is our own Unix for the Lisa, written entirely in Pascal: kernel, runtime library, shell and commands, cross-compiled by Free Pascal on the host ([docs/carthage.md](docs/carthage.md)). It runs on the Lisa 2/5, the Lisa 2/10 Widget and the Macintosh XL, with logins on the console and serial port B, ed and vi, job control, fsck and lpr. No floppies are needed:

```
make carthage-tools                 # once: the 68000 cross compiler (fetches Free Pascal 3.2.2)
scripts/carthage.sh install         # build Carthage and a fresh ProFile (or: install 2/10, install macxl)
scripts/carthage.sh start           # a window: log in as root or lisa
make carthage-check                 # boot, log in, power off and fsck on all three models
```

`lisarun --install carthage --hd FILE` writes the disk and its machine preset (`FILE.settings`) by itself. Clear is ESCAPE (for vi) and Apple is CONTROL. `poweroff` shuts down. Serial port B has a login (`ttyb` in `/etc/ttys`): start lisarun with `--port-b pty:LINK` and use `screen LINK 9600` for a second login; `--printer FILE.pdf` catches what `lpr` prints. Details: [docs/worklog/2026-12-14-carthage.md](docs/worklog/2026-12-14-carthage.md)

## Models

`lisarun --model` picks one of the Lisa family's models; `--ram` sets the memory (512K, 1M, 1.5M or 2M). The table is checked against the Lisa FAQ (sections 3.3.1, 3.3.2, 3.8.2, 3.14.5, 3.15.2); `scripts/check-models.sh` boots each one.

| `--model` | Machine | Boot ROM | I/O ROM | Floppy drives | Hard disk (`--hd`) | Memory |
|---|---|---|---|---|---|---|
| `lisa1` | Lisa 1 (1983) | H (C on the real thing; `--boot-rom C`) | 40 (341-0138) | two 860K Twiggy | 5 MB ProFile, parallel port | 512K-2M (1M default) |
| `2/5` | Lisa 2 with ProFile (1984) | H | A8 (341-0290-B) | one 400K Sony | 5 MB ProFile, external parallel port | 512K-2M (1M default) |
| `2/10` | Lisa 2/10 | H | 88 (341-0281-D; VIAs at CPU/4) | one 400K Sony | 10 MB Widget, internal | 512K-2M (1M default) |
| `macxl` | Macintosh XL with the Screen Kit | 3A (608x431 square dots) | 88 | one 400K Sony | 10 MB Widget, internal | 512K-2M (1M default) |

Any model can also have a second ProFile on Apple's Dual Parallel Port card in an expansion slot (`--card-hd FILE`, `--card-slot 1-3`, `--card-port upper|lower`). Without `--model`, lisarun makes the machine it always has (boot ROM H, I/O ROM 88 with the VIAs on the E clock, a ProFile), so existing hard disk images keep working. The Lisa 1 to Lisa 2 upgrade (the ROM and drive swap) is the same ProFile and `--pram` file run with `--model lisa1` and then `--model 2/5`; as on the real upgrade, the Lisa 1's Office System 1.0 does not start on the Lisa 2 until the Lisa 2's Office System is installed over it with Don't Erase, which keeps the Lisa 1's files (`scripts/check-models.sh upgrade`). Details: [docs/worklog/2026-12-11-lisa2-models.md](docs/worklog/2026-12-11-lisa2-models.md).

## Documentation

| Document | Contents |
|---|---|
| [docs/design-spec.md](docs/design-spec.md) | emulator design spec, milestones M0-M10 |
| [docs/gioconda.md](docs/gioconda.md) | lisarun on Gioconda, the Pascal Unix with a Lisa-like desktop: building, running, what is different |
| [docs/settings.md](docs/settings.md) | the window's menu (disks, settings), the settings file and its keys |
| [docs/roadmap-1024.md](docs/roadmap-1024.md) | the M0-M10 milestones divided into exactly 1024 checkable steps, with progress |
| [docs/carthage.md](docs/carthage.md) | M9 draft design for Carthage, our own Unix for the Lisa written entirely in Pascal: swapping kernel for the 68000 and segment MMU, runtime library, shell and commands |
| [docs/synthetic-roms.md](docs/synthetic-roms.md) | draft design for independently written boot and card ROMs that replace Apple's (which are then removed), with a check that they share no code with Apple's |
| [docs/synthetic-roms-spec.md](docs/synthetic-roms-spec.md) | the replacement boot ROM's interface, from a census of what every system calls and reads (`lisarun --rom-trace`, `scripts/rom-census.py`); hand-off golden files in `tests/rom-golden/` |
| [docs/roadmap-cards.md](docs/roadmap-cards.md) | M11, after the 1024: theorised 68020/030/060 accelerator and Quadra-style colour graphics card, and what cpu_cabinet provides for them |
| [docs/research/hardware-notes.md](docs/research/hardware-notes.md) | M0 hardware research: models, MMU (SORG/SLIM), video, I/O board, storage, boot ROM, open questions |
| [docs/research/software-notes.md](docs/research/software-notes.md) | M0 software research: Lisa OS/Workshop/MacWorks, CHM source status, TOSEC image set |
| [docs/research/resource-catalog.md](docs/research/resource-catalog.md) | every located ROM/OS/manual resource with URLs |
| [docs/manuals/](docs/manuals/PROVENANCE.md) | captured text of primary documents (boot ROM listing intro, hardware manual, CS460 notes, LisaFAQ) with provenance |
| [docs/handoff-opencode.md](docs/handoff-opencode.md) | notes for the successor LLM continuing the coding: doctrine, architecture rules, gotchas |
| scripts/fetch-resources.sh | downloads ROMs, OS disks and manual PDFs for development |

## Repository layout

```
pascal/lisarun.pas        lisarun, the emulator (Free Pascal): command line, window, run loop
pascal/src/               the machine: m68k.pas (68000 core), lisammu.pas (the Lisa MMU),
                          lisabus.pas, lisaio.pas (VIAs), cops.pas, floppyctl.pas (6504
                          floppy controller, Sony and Twiggy), profile.pas (ProFile and
                          Widget), scc.pas and seriallink.pas (serial ports, modem),
                          imagewriter.pas, display.pas and winmenu.pas (the SDL2 window
                          and its menu), settings.pas, hdinstall.pas (--install)
pascal/tests/             Free Pascal unit tests, and Musashi vector generators for the CPU
lisa_emu/                 the Python reference: the first 68000 core, MMU, VIA, video,
                          floppy and ProFile models, assembler and disassembler, that the
                          Pascal port was checked against (pascal/tests/lockstep.py)
tests/                    Python tests (pytest): CPU known-answer tests, MMU, ROM boot,
                          debugger, packaging, printer, Wayfarer helper
apps/                     original Office System applications (Lisa Pascal source):
                          Darkroom, Folio, Inkwell, Ledger, Quill, Stacks, Switchboard,
                          Wayfarer
scripts/                  install, boot and regression scripts (check-*.sh, xenix.sh),
                          disk tools (lisafs.py, unpack-tosec.py), host helpers
images/roms/              boot, I/O and disk ROMs
third_party/              Musashi (the reference CPU for the vector tests) and two
                          python_to_pascal units (ArgParse, PyTypes)
docs/                     design spec, roadmap, settings, running, worklogs, research
```

Build and test:

```
make -j all        # lisarun and the test programs, into build/
make check         # the tests that need no disk images (what CI runs)
make test          # everything, including the disk tests (needs the TOSEC zip)
```

`make check` and `make test` need `python3 -m pip install pytest`. The disk tests read `images/disks/Apple_Lisa_TOSEC_2012_04_23.zip`, which is not kept in git; `scripts/fetch-resources.sh` downloads it.

## House conventions

Follows the Pre-1990 Emulation Campaign doctrine: spec before code, Python first (Go/C fallback only if speed binds), own emulation code (no wrappers around other emulators), macOS/Linux targets, and [C]/[S]/[TBD] confidence marks in the spec.

## Acknowledgements

This project builds on the work of LisaEm, MAME, Musashi, Apple, the Computer History Museum, bitsavers and others. [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md) credits them and records where this project has referred to other emulators' source. Because their source has been consulted, this is not a clean-room implementation.

## Licence

The project's own code and documentation are under the [MIT licence](LICENSE). Third-party material kept in the repository (Musashi, Apple ROMs, disk images, captured manuals) is not covered and keeps its own terms; see `LICENSE` for the list and [NOTICE](NOTICE) for the abandonware policy.

## Software assets and licensing

- The Lisa OS 3.1 source (Computer History Museum release, January 2023) is **not** kept in this repo: the museum distributes it under the Apple Academic License Agreement, which does not allow redistribution. Nothing in the build or the tests needs it. Code comments and research notes cite it by its paths in the CHM release (for example `LISA_OS/OS/source-LDEQU.TEXT`). To read those files, download the source from the museum ([info.computerhistory.org/apple-lisa-code](https://info.computerhistory.org/apple-lisa-code), after accepting the licence) and unpack it to `images/source/Lisa_Source/`, which git ignores.
- ROM and disk images committed here are for development and regression testing only, and are presumed abandonware; rights-holders who object can open an issue and the image will be removed promptly.
