# lisarun on Gioconda

Gioconda (https://github.com/telperion2025/Gioconda) is a Unix written in
Pascal, with a desktop in the manner of the Lisa. lisarun runs on it as a
program in a window. Tested with Gioconda 0.32 in QEMU, on 27 December 2026.

There is no SDL2 there. `pascal/src/sdl2gioconda.inc` has the functions of
`sdl2lib.pas` instead, made with Gioconda's windows (`appwin`) and
`/dev/dsp`; `seriallink.pas` opens Gioconda's pseudo-terminals. Nothing else
in the emulator knows about it.

## Building it

On Gioconda, in this folder:

    mkdir -p build
    fpc -O3 -Mobjfpc -Fupascal/src -Futhird_party/python_to_pascal -obuild/lisarun pascal/lisarun.pas

On another computer that has built Gioconda (see its README):

    scripts/gioconda-build.sh ../Gioconda x86_64      # or aarch64

## Running it

    build/lisarun --window --rom-set synthetic --model 2/5 --hd build/carthage-25.img --boot-hd

Ctrl and Alt are the Lisa's Apple key, except for what the desktop itself
does with Alt. The Machine menu, or F10, has the disks and settings.

## What is different

- Gioconda 0.32 tells programs that a key was pressed, not that it was let
  go. So no key can be held down on the Lisa, and Shift with a click does
  nothing. Its pointer cannot be hidden either: it lies over the Lisa's own.
  Compiled on a later Gioconda (one whose `man appwin` has `WP_NONE`),
  lisarun has neither fault, but that copy of it takes no keys on 0.32.
- No full screen, and no dropping of disk images on the window.
