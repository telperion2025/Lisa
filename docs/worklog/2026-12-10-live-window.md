# 2026-12-10: a live window (SDL2)

## Result

`lisarun --window` shows the Lisa's screen live, takes the host's keyboard
and mouse, and plays the speaker through the host's sound:

    build/lisarun --hd build/office-hd.img --disk '' --no-forcing --window

| ROM self-test | ROM startup menu, cursor following the host pointer |
|---|---|
| ![self-test](2026-12-10-live-window-selftest.png) | ![startup menu](2026-12-10-live-window-startup.png) |

- **Screen.** The 720x364 frame buffer at the video latch's page is drawn
  about 60 times a second, 720x546 at `--scale 1`: the Lisa's 4:3 screen
  with its 2:3 (taller than wide) dots [C, hardware-notes section 3].
  The window can be resized; the image keeps its shape, letterboxed.
- **Speed.** `--window` runs at `--speed lisa` (a real Lisa's speed) unless
  `--speed` says otherwise; with `--speed turbo` it runs flat out and the
  window still updates 60 times a second. It runs until the window is
  closed or the OS turns the power off, unless `--steps` is given.
- **Keyboard.** Host keys go to the COPS as Lisa keycodes by position, from
  the Final US layout in LISA_OS/LIBHW/libhw-LEGENDS.TEXT (the same table
  `scripts/lisa-type.py` uses, and checked against it). Alt is Option, the
  Mac Command key or Ctrl is Command, the arrow keys are the numeric pad's
  arrows, F12 is the power button. Host key repeat is dropped; the OS
  repeats keys itself.
- **Mouse.** The Lisa's cursor follows the host pointer: in the boot ROM
  (tried here) and in the OS (the same method, not yet tried): each frame the cursor's location as the
  software keeps it is read, and a small relative move is sent towards the
  pointer (the same idea as the input script's `mouseto`), so the ROM's
  and the OS's mouse scaling do not matter. The OS's location is LibHW's
  MousX/MousY, found as `mouseto` found it (now `pascal/src/osmouse.pas`).
  The ROM's is the word pair at physical $486/$488 [S]: found by moving
  the mouse 30 units right, then 20 down, in the startup menu with
  `--input` and comparing `--dump 0:1000`; x went $168 -> $195 (the ROM
  scales x by 1.5), y $B6 -> $CA. While neither is known (the OS loading),
  the pointer's motion is passed on as it is.
- **Sound.** The speaker's samples (`speaker.pas`) are queued to SDL audio
  each frame. Checked with SDL's disk audio driver: a 24.7 s run gave the
  same 2,318 sounding samples live as `--sound` recorded to the WAV file.
- **Closing.** Closing the window presses the Lisa's power button, so the
  OS can put its files away and power off; closing it again quits at once.
  The ProFile image is saved on the way out, as before.
- **Scripts.** With `--input`, the script plays in the window (host input
  is ignored until its last event), then the window stays live.

## SDL2 is loaded at run time

`pascal/src/sdl2lib.pas` binds the 25 or so SDL2 functions used, with
`dynlibs`, when `--window` is given. So:

- lisarun still builds with only Free Pascal: no SDL2 development package,
  no Pascal SDL headers, no change to the Makefile.
- Headless and scripted runs need no SDL2 at all (`ldd build/lisarun` has
  no SDL in it), and run exactly as before.
- At run time it looks for `$LISA_SDL2`, then on macOS Homebrew's
  `/opt/homebrew/lib` and `/usr/local/lib`, MacPorts, the SDL2 framework;
  on Linux `libSDL2-2.0.so.0`. On a Mac: `brew install sdl2`.

The audio functions are bound too (optional), so other parts can reuse the
same layer.

## Not done yet

- Only tried on Linux (Xvfb, software rendering). macOS should work the
  same way (FPU exceptions are masked for Cocoa), but has not been run.
- The OS's mouse tracking could not be tried here: the disk images are not
  in this container. The ROM's tracking and the keycode table were checked.
- The Mac XL's square-pixel mode (roadmap step 399) and a key for screen
  captures from the window.
