# The Mac app

Roadmap M10-MacApp (steps 944-978). `make app` on a Mac builds
`build/Lisa.app` and `build/Lisa-VERSION.dmg`: lisarun's window in an
ordinary Mac application, with its own menu bar, opened by a double-click
with no Terminal and nothing else to install.

## Why this wrapper (step 944)

The app is lisarun itself, the same Free Pascal program and the same SDL2
window, put in an `.app` bundle with SDL2 inside it. The menu bar is added
to the one SDL2 makes, with Free Pascal's Objective-Pascal and its Cocoa
headers (`pascal/src/macmenus.pas`), and its items call the same code as
lisarun's own F10 menu. So:

- there is one emulator, not a second front end to keep in step: whatever
  lisarun does, the app does, and `lisarun --window` from a Terminal is the
  same program;
- nothing but Free Pascal and Xcode's command line tools is needed to build
  it (no Xcode project, no Swift, no Lazarus);
- the same approach carries to Linux and Windows (M10): the bundle steps
  change, the program does not.

A Swift or Lazarus front end would give native dialogs everywhere and a
settings window drawn by AppKit, at the price of a second program and a way
for the two to talk. The dialogs the app needs (open, save, alerts) are
Cocoa's already, through Objective-Pascal, so that price buys little.

## Installing

Open `Lisa-VERSION.dmg` and drag Lisa to Applications.

Until the app is signed with a Developer ID and notarized (steps 969-970),
macOS stops a downloaded copy the first time ("Apple could not verify
Lisa"). On macOS 15 and later: click Done, then System Settings, Privacy &
Security, scroll to Security and click Open Anyway beside Lisa, and confirm.
(On macOS 14 and earlier, Control-click Lisa in Applications and choose
Open.) Or, in Terminal, `xattr -dr com.apple.quarantine /Applications/Lisa.app`.
A copy you built yourself with `make app` opens without any of that on the
Mac that built it.

## The ROMs

The app runs on **ROM S**, the project's own boot ROM
([docs/synthetic-roms.md](synthetic-roms.md)), which is built into it
(`Contents/Resources/roms-synth`): it opens and starts a Lisa with nothing
else to find. ROM S starts the Office System, the Workshop, Xenix, MacWorks
and Carthage on every model; its start-up screen and Startup From menu are
its own, not Apple's. The floppy controller runs on lisarun's built-in
tables, so no I/O ROM file is needed either.

Apple's ROMs are an option, for those who have them: put the `.bin` files
in

    ~/Library/Application Support/Lisa/ROMs

(Machine, Show ROM Folder opens it) and choose Machine, Apple's ROMs (from
the ROM Folder). The app needs the boot ROM for the model: `lisa2_boot_hi_H.bin`
and `lisa2_boot_lo_H.bin` for the Lisa 1 and Lisa 2, `macxl_boot_hi_A.bin`
and `macxl_boot_lo_A.bin` for the Macintosh XL; the I/O ROMs
(`lisa2_5_disk_rom_290B.bin`, `lisa2_10_disk_rom_281D.bin`,
`lisa1_io_rom_twiggy_0138*.bin`) are used if they are there. If they are
not there it says which are missing and stays on ROM S; if a machine's
model needs one that has gone, it says so and starts on ROM S, rather than
quitting. Machine, Built-in ROM (ROM S) goes back. The choice is kept in
`~/Library/Application Support/Lisa/rom-set` and holds for every machine.

`make app WITH_ROMS=1` puts Apple's ROMs inside the app as well, for a
copy that is yours alone: they are Apple's, not ours to hand out.

## Machines

Each Lisa the app runs is a folder of its own:

    ~/Library/Application Support/Lisa/Machines/<name>/
        settings        the settings file (docs/settings.md)
        hd.image        the hard disk (made the first time the Lisa writes to it)
        pram.bin        the parameter memory the Lisa's battery keeps
        printout.pdf    what the ImageWriter printed, written at power-off

The paths in `settings` are relative to the folder, so a machine can be
copied or backed up whole. The first machine is "Lisa 2-5", a Lisa 2 with
a ProFile. File, New Machine asks for a name and a model; File, Open
Machine opens another; File, Show Machine Folder shows it in the Finder.
Floppy images are looked for first in `~/Library/Application
Support/Lisa/Disks`.

A new machine's hard disk is blank, so its first start-up ends on ROM S's
start-up menu ("The hard disk has no start-up program"; Apple's ROM shows
error 84). If you have a hard disk image with a system on it, choose it with
Disks, Attach Hard Disk: the Lisa starts up from it at once. To put the Office System or the
Workshop on it, copy their floppy images (the TOSEC or bitsavers names, as
docs/settings.md lists) into the Disks folder, then Disks, Disks and
Installers (F10), and one of the New hard disk items. The installers run by
themselves, at full speed, and the Lisa then starts up from the hard disk.

## The menus

The items have no Command-key shortcuts: the Command key is the Lisa's
Apple key, and the Lisa's own applications use it. The F-keys work as in
lisarun: F8 insert, F9 eject, F10 lisarun's menu, F12 the power button.

| Menu | Items |
|---|---|
| Lisa | About, Hide, Quit (Quit shuts the Lisa down first, so the hard disk is saved clean) |
| File | New Machine..., Open Machine..., Save Screenshot..., Show Machine Folder, Close Window |
| Edit | Copy Screen (a picture of the screen on the clipboard), Paste Text as Keystrokes |
| Disks | Insert Floppy..., Insert Recent, Eject Floppy, New Blank 400K or 800K Floppy, Attach Hard Disk..., Detach Hard Disk, Disks and Installers (F10) |
| Machine | Lisa 1, Lisa 2/5, Lisa 2/10, Macintosh XL; Power Button (F12), Reset; Built-in ROM (ROM S) or Apple's ROMs; Show ROM Folder; Settings... |
| Speed | Lisa Speed, Twice as Fast, Four Times as Fast, As Fast as Possible |
| View | Actual, Double and Triple Size; Lisa Dots (the 4:3 screen) or Square Dots; Full Screen |
| Window | macOS's own: Minimize, Zoom |

- **Eject Floppy** on a Lisa 1 presses the Twiggy drive's button, and the
  Lisa ejects the disk. The Lisa 2's Sony drive has no button, so on a Lisa
  2 it pulls the disk out, after asking: put the disk away on the Lisa
  first (Eject in the Office System, Unmount in the Workshop).
- **Attach** and **Detach Hard Disk** change the hard disk for the next
  start-up; they work while the Lisa is off. Attach also works while the
  Lisa's disks are blank, and starts it up again at once.
- **Machine type**: changing it while the Lisa runs shuts it down first and
  starts it again as the new model. The Lisa 1 and 2/5 share the ProFile,
  the 2/10 and Macintosh XL the Widget; a machine's hard disk does not move
  between the two kinds, so for that make a new machine.
- **Reset** starts the Lisa again at once, as the reset button does: what
  was not saved is lost, and the Lisa checks its hard disk as it starts.
- **Settings...** opens the Settings page of lisarun's menu over the
  screen: every setting of the machine's settings file, saved as it is
  changed.
- **Paste Text as Keystrokes** types the clipboard's text on the Lisa's
  keyboard, a key at a time (letters, digits, punctuation, Return and Tab;
  anything else is left out).
- **Copy Screen** and **Save Screenshot** give the screen as a PNG, 720x546
  for the Lisa (its 4:3 shape) and 608x431 for the Macintosh XL.
- **Speed**: Twice and Four Times as Fast keep the Lisa's own timing and
  sound, only quicker; As Fast as Possible is lisarun's turbo.

Closing the window presses the Lisa's power button, so the OS puts its
files away and turns itself off; closing it again while that goes on asks
before cutting the power. Disk images dropped on the window or on the
app's Dock icon go in the floppy drive.

## The Office System's desktop

The Office System predates the Macintosh, and works a little differently:

- **Close a window** by double-clicking the small icon at the left end of
  its title bar, or with File/Print, Set Aside (or Save & Put Away for a
  document). There is no close box.
- **A blank white icon** is an open one: its window is on the screen. The
  picture comes back when the window is closed.
- **Start an application** from its stationery: double-click LisaWrite
  Paper, say, to tear off a new document, then double-click the document.
  Double-clicking LisaWrite itself only shows a note that says so. The
  Calculator and the Clock open directly.

## The keyboard and mouse

| Mac | Lisa |
|---|---|
| Command (or Control) | Apple |
| Option | Option |
| Escape, Clear, or Num Lock | Clear (Escape in Xenix and Carthage) |
| Fn-Return or the keypad's Enter | Enter |
| the arrow keys | the keypad's arrows |
| F12 | the power button |

The Lisa's cursor follows the Mac's pointer, which is hidden over the
Lisa's screen: there is nothing to capture or release.

## Building it

On a Mac with Xcode's command line tools (`xcode-select --install`):

1. Free Pascal 3.2.4 (or 3.2.2): the installer `fpc-3.2.4.intelarm64-macosx.dmg` from
   freepascal.org has the Apple silicon and Intel compilers, for a
   universal app. Homebrew's `brew install fpc` builds for this Mac only.
2. ROM S: `make carthage-tools synth-rom` (the m68k cross tools, once;
   they need GNU binutils for m68k, as `scripts/carthage-tools.sh` says), or copy the `synth_*.bin` files of a Linux build into
   `build/synth` (CI's `synth-rom` artifact has them), or point `SYNTH_DIR`
   at them.
3. `make app`. It fetches SDL2's universal framework (2.32.10) from
   libsdl.org's GitHub release once, into `build/mac`.

`scripts/make-mac-app.sh` takes, in the environment: `SYNTH_DIR`, `VERSION` (default:
the latest `v*` tag), `ARCHS`, `WITH_ROMS=1`, `SIGN_ID` and
`NOTARY_PROFILE` (below), `BUNDLE_ID` (default
`io.github.telperion2025.lisa`) and `NO_DMG=1`. The version shown in
About is the tag's; the build number is the commit count.

CI builds the app and the DMG on each pull request (the macOS job), and a
`v*` tag attaches the DMG to that release.

`scripts/check-app.sh` (`make appcheck`) checks the app's start-up on any
host: a first start on ROM S with no ROM message, Apple's ROMs chosen but
missing (a note, ROM S), Apple's ROMs chosen and there, and no ROM at all
(a message, exit 1).

## Tried on a Mac

2026-12-15, an Intel Mac on macOS 15.8.1 with Free Pascal 3.2.2: `make app`
built the universal app and the DMG; the first run without ROMs gave the
message and opened the ROMs folder; with the ROMs the window showed the
boot ROM's self-test and the menu bar above; View, Double Size; Speed,
Four Times as Fast; File, Save Screenshot (720x546 PNG); Edit, Copy
Screen; Machine, Settings; and Quit (the Lisa powered off, the PRAM saved)
all did what they say. `scripts/check-app.sh` passed on the app's binary.
(That was before ROM S became the default; the first start then asked for
Apple's ROMs.)

## Signing and notarizing (steps 969-970)

Without `SIGN_ID` the app is signed ad hoc. For a Developer ID:

    xcrun notarytool store-credentials lisa-notary --apple-id YOU --team-id TEAM
    SIGN_ID="Developer ID Application: NAME (TEAM)" NOTARY_PROFILE=lisa-notary make app

signs the framework, the app (with the hardened runtime) and the DMG,
sends the DMG to Apple's notary service and staples the ticket to it.
