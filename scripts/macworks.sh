#!/usr/bin/env bash
# macworks.sh - run Macintosh software on the emulated Lisa with MacWorks
# XL 3.0, as a Macintosh XL with the Screen Kit (lisarun --macxl: boot
# ROM 3A, 608x431 square-dot screen).
#
#   scripts/macworks.sh floppy  [lisarun options]   start from the floppies
#   scripts/macworks.sh install [HD_IMAGE]          put MacWorks on a ProFile
#   scripts/macworks.sh start   [lisarun options]   start from the ProFile
#   scripts/macworks.sh check                       headless check, screens
#
# floppy: a live window (--window). The boot ROM's Startup From menu comes
#   up, the script presses Apple-2 for the floppy, MacWorks XL loads and
#   ejects its disk, and the script puts in the MacWorks System Disk (a
#   Mac disk: System, Finder and the desk accessories). The Finder then
#   comes up and the window is yours. Changes to the floppy are not saved.
#
# install: headless, about two minutes. Starts MacWorks from the floppies
#   with an empty 5 MB ProFile (HD_IMAGE, default build/macworks-hd.img)
#   and drives the MacWorks System Disk's Hard Disk Install as the Screen
#   Kit manual describes: Erase, OK, the MacWorks XL disk and the System
#   Disk in turn, name it Hard Disk, then drag the System Folder to the
#   hard disk icon and Special > Shut Down. This runs as a plain Lisa 2
#   (boot ROM H, 720x364), where the Finder shows the new disk's icon on
#   screen to drop the System Folder on; the ProFile it makes is the same.
#
# start: a live window, starting up from that ProFile: the Finder with the
#   Hard Disk icon, about 60M steps in. What you do on the hard disk is
#   saved (the ProFile image is written back when the run ends). Shut
#   Down from the Special menu turns the Lisa off cleanly.
#
# check: headless. Starts from a copy of the ProFile, opens the Note Pad,
#   types a line, closes it and shuts down; starts up again and opens the
#   Note Pad, which has the line; opens the Calculator and works out
#   1984*2. Screens go to build/macworks-*.png. Fails if a start-up did not
#   end as expected (power off, screen saved).
#
# WIDGET=1 makes the machine a Macintosh XL as Apple sold it, with the
# internal 10 MB Widget (lisarun --model macxl): install runs on a Lisa
# 2/10 (--model 2/10, boot ROM H, the Widget as the hard disk) and start
# and check on --model macxl. Its hard disk and parameter memory are
# build/macworks-widget.img and build/macworks-widget.pram.
#
# MODEL=2/5 runs it all on a Lisa 2/5 (lisarun --model 2/5: boot ROM H,
# its 720x364 screen, the external ProFile): build/macworks-2_5.img.
#
# The parameter memory (the Lisa's battery-backed settings, with the
# Mac's parameter RAM inside it) is kept in build/macworks.pram, so Mac
# settings such as key repeat persist like on a real machine.
#
# The disks are the bitsavers MacWorks XL 3.0 images (bits/Apple/Lisa/
# macworks_xl: MacWorksXL_3.0_May1985.dc42 and MacWorksXL_Sys_Disk.dc42),
# looked for in $MACWORKS_DISKS, images/disks/macworks_xl and
# ~/mirrors/bitsavers-lisa/bits/macworks_xl. They are copied to
# build/macworks/ and the copies used.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# What to do.
MODE=${1:-floppy}
[ $# -gt 0 ] && shift
make -s build/lisarun

# The files for the machine, which depend on the model chosen.
BOOT=MacWorksXL_3.0_May1985.dc42
SYS=MacWorksXL_Sys_Disk.dc42
OUT=build/macworks
PRAM=build/macworks.pram
HD=build/macworks-hd.img
INSTALL_ARGS=()
XL_ARGS=(--macxl)
if [ "${MODEL:-}" = 2/5 ]; then
  PRAM=build/macworks-2_5.pram
  HD=build/macworks-2_5.img
  INSTALL_ARGS=(--model 2/5)
  XL_ARGS=(--model 2/5)
elif [ "${WIDGET:-}" = 1 ]; then
  PRAM=build/macworks-widget.pram
  HD=build/macworks-widget.img
  INSTALL_ARGS=(--model 2/10)
  XL_ARGS=(--model macxl)
fi
# Find the disks and work with copies.
mkdir -p "$OUT"
for dir in "${MACWORKS_DISKS:-}" images/disks/macworks_xl "$HOME/mirrors/bitsavers-lisa/bits/macworks_xl"; do
  if [ -n "$dir" ] && [ -f "$dir/$BOOT" ] && [ -f "$dir/$SYS" ]; then
    [ "$dir" -ef "$OUT" ] || cp -f "$dir/$BOOT" "$dir/$SYS" "$OUT/"
    break
  fi
done
if [ ! -f "$OUT/$BOOT" ] || [ ! -f "$OUT/$SYS" ]; then
  echo "macworks.sh: no $BOOT and $SYS: set MACWORKS_DISKS to their folder" >&2
  exit 1
fi

menu() {                    # menu X Y: pull down the Mac menu at X, choose Y
  echo "+1 mouseto $1 9"
  echo "+200000 button down"
  echo "+3000000 mouseto $(($1 + 17)) $2"
  echo "+500000 button up"
}
# Types a text, with more time between the keys, because the Mac's keyboard
# code is slower.
type_text() { python3 -I scripts/lisa-type.py "$1" 400000; }
png() { python3 -I scripts/pbm-to-png.py "$@"; }

# Each mode in its turn.
case "$MODE" in
  floppy)
    # Step counts as --speed lisa (the window's) counts them: the Startup
    # From menu is up by 15M steps.
    cat > build/macworks-floppy.input <<EOF
18000000 key 7F down
+30000 key 71 down
+30000 key 71 up
+30000 key 7F up
+1 insert $OUT/$SYS
EOF
    exec build/lisarun "${XL_ARGS[@]}" --pram "$PRAM" --disk "$OUT/$BOOT" \
      --input build/macworks-floppy.input --window "$@"
    ;;

  install)
    HD=${1:-$HD}
    rm -f "$HD"
    # The clicks of the installation.
    {
      echo "20000000 insert $OUT/$SYS"
      echo "+380000000 mouseto 515 100"   # Hard Disk Install, selected
      echo "+200000 click"
      echo "+2000000 mouseto 0 0"
      menu 52 43                          # File > Open
      echo "+60000000 mouseto 243 154"    # unreadable disk: Erase
      echo "+200000 click"
      echo "+100000000 mouseto 504 154"   # will copy MacWorks: OK
      echo "+200000 click"
      echo "+1 insert $OUT/$BOOT"         # insert your MacWorks XL disk
      echo "+1 insert $OUT/$SYS"          # and the System Disk again
      echo "+200000000 mouseto 465 157"   # name this disk: OK (Hard Disk)
      echo "+200000 click"
      echo "+150000000 screen build/macworks-install.pbm"
      echo "+1000000 mouseto 510 153"     # installation completed: OK
      echo "+200000 click"
      echo "+40000000 mouseto 387 180"    # drag the System Folder
      echo "+500000 button down"
      echo "+2000000 mouseto 680 117"     # to the Hard Disk icon
      echo "+2000000 button up"
      echo "+200000000 screen build/macworks-copied.pbm"
      menu 183 123                        # Special > Shut Down
    } > build/macworks-install.input
    build/lisarun ${INSTALL_ARGS[@]+"${INSTALL_ARGS[@]}"} --disk "$OUT/$BOOT" --hd "$HD" --pram "$PRAM" \
      --input build/macworks-install.input --steps 1500000000 --fixed-clock 2>&1 \
      | grep -v '^input:' | tee build/macworks-install.log
    grep -q 'powered off by the OS' build/macworks-install.log ||
      { echo "macworks.sh: the install did not end with Shut Down" >&2; exit 1; }
    png build/macworks-install.pbm build/macworks-copied.pbm
    echo "MacWorks XL is on $HD: scripts/macworks.sh start"
    ;;

  start)
    [ -f "$HD" ] || { echo "no $HD: run scripts/macworks.sh install first" >&2; exit 1; }
    exec build/lisarun "${XL_ARGS[@]}" --no-forcing --pram "$PRAM" --disk '' --hd "$HD" --window "$@"
    ;;

  check)
    [ -f "$HD" ] || { echo "no $HD: run scripts/macworks.sh install first" >&2; exit 1; }
    # Check on copies, so that the disk stays as it is.
    cp "$HD" build/macworks-check-hd.img
    cp -f "$PRAM" build/macworks-check.pram 2>/dev/null || rm -f build/macworks-check.pram
    run() {                 # run NAME STEPS: script on stdin
      cat > "build/macworks-$1.input"
      build/lisarun "${XL_ARGS[@]}" --no-forcing --pram build/macworks-check.pram --disk '' \
        --hd build/macworks-check-hd.img --input "build/macworks-$1.input" \
        --steps "$2" --fixed-clock 2>&1 | grep -v '^input:' | tee "build/macworks-$1.log"
    }
    {
      echo "60000000 screen build/macworks-finder.pbm"
      menu 20 107                         # Apple > Note Pad
      echo "+20000000 move 0 0"
      type_text ' Typed on an emulated Macintosh XL.'
      echo "+5000000 screen build/macworks-notepad.pbm"
      echo "+1 mouseto 113 60"            # close the Note Pad: saves it
      echo "+200000 click"
      echo "+10000000 move 0 0"
      menu 183 123                        # Special > Shut Down
    } | run notepad 400000000
    grep -q 'powered off by the OS' build/macworks-notepad.log ||
      { echo "macworks.sh: the first start-up did not end with Shut Down" >&2; exit 1; }
    {
      echo "60000000 move 0 0"
      menu 20 107                         # the Note Pad again
      echo "+20000000 screen build/macworks-reopened.pbm"
      menu 20 123                         # Apple > Calculator
      echo "+20000000 move 0 0"
      type_text '1984*2='
      echo "+5000000 screen build/macworks-calculator.pbm"
    } | run reopen 200000000
    png build/macworks-finder.pbm build/macworks-notepad.pbm \
      build/macworks-reopened.pbm build/macworks-calculator.pbm
    echo "screens: build/macworks-{finder,notepad,reopened,calculator}.png"
    ;;

  *)
    echo "usage: scripts/macworks.sh floppy|install|start|check [options]" >&2
    exit 2
    ;;
esac
