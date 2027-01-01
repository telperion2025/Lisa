#!/usr/bin/env bash
# macworks-plus.sh - Sun Remarketing's MacWorks Plus 1.0 (1988) on the
# emulated Lisa 2 with the double-sided 800K drive (lisarun --double-sided,
# as Sun's 800K upgrade fitted).
#
#   scripts/macworks-plus.sh floppy  [lisarun options]   the installer disk
#   scripts/macworks-plus.sh install [HD_IMAGE]          MacWorks Plus on a ProFile
#   scripts/macworks-plus.sh start   [lisarun options]   start from the ProFile
#
# floppy: a live window. MacWorks Plus loads from its 400K boot disk and
#   ejects it; the script puts in the 800K installer disk (MW+ INSTALLER,
#   System and Finder with MW+Install) and the Finder comes up.
#
# install: headless, about three minutes. Starts as above with an empty
#   5 MB ProFile (HD_IMAGE, default build/macworks-plus-hd.img), runs
#   MW+Install, picks Internal Hard Disk and Continue, then drags the
#   installer disk's System Folder to the new MW+ HardDisk and shuts down.
#   Screens go to build/macworks-plus-*.png.
#
# start: a live window, starting up from that ProFile to the Finder.
#
# The disks are bitsavers' bits/Apple/Lisa/macworksPlus images
# (macworksplus_boot_1988_400k.dc42 and macworksplus_install.dc42),
# looked for in $MACWORKS_DISKS, images/disks/macworks_plus and
# ~/mirrors/bitsavers-lisa/bits/macworksPlus, and copied to build/macworks/.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# What to do, and the files for it.
MODE=${1:-floppy}
[ $# -gt 0 ] && shift
make -s build/lisarun

BOOT=macworksplus_boot_1988_400k.dc42
INST=macworksplus_install.dc42
OUT=build/macworks
PRAM=build/macworks-plus.pram
HD=build/macworks-plus-hd.img

# Find the disks and work with copies.
mkdir -p "$OUT"
for dir in "${MACWORKS_DISKS:-}" images/disks/macworks_plus "$HOME/mirrors/bitsavers-lisa/bits/macworksPlus"; do
  if [ -n "$dir" ] && [ -f "$dir/$BOOT" ] && [ -f "$dir/$INST" ]; then
    [ "$dir" -ef "$OUT" ] || cp -f "$dir/$BOOT" "$dir/$INST" "$OUT/"
    break
  fi
done
if [ ! -f "$OUT/$BOOT" ] || [ ! -f "$OUT/$INST" ]; then
  echo "macworks-plus.sh: no $BOOT and $INST: set MACWORKS_DISKS to their folder" >&2
  exit 1
fi

menu() {                    # menu X Y: pull down the Mac menu at X, choose Y
  echo "+1 mouseto $1 9"
  echo "+200000 button down"
  echo "+3000000 mouseto $(($1 + 17)) $2"
  echo "+500000 button up"
}
png() { python3 -I scripts/pbm-to-png.py "$@"; }

# Each mode in its turn.
case "$MODE" in
  floppy)
    # MacWorks Plus ejects its boot disk about 11M steps in.
    echo "60000000 insert $OUT/$INST" > build/macworks-plus-floppy.input
    exec build/lisarun --double-sided --pram "$PRAM" --disk "$OUT/$BOOT" \
      --input build/macworks-plus-floppy.input --window "$@"
    ;;

  install)
    HD=${1:-$HD}
    rm -f "$HD"
    # The clicks of the installation.
    {
      echo "60000000 insert $OUT/$INST"
      echo "+150000000 mouseto 680 48"    # the MW+ INSTALLER icon
      echo "+3000000 click"
      menu 52 43                          # File > Open
      echo "+40000000 mouseto 45 105"     # MW+Install
      echo "+3000000 click"
      menu 52 43                          # File > Open
      echo "+100000000 screen build/macworks-plus-installer.pbm"
      echo "+1 mouseto 253 166"           # Internal Hard Disk
      echo "+3000000 click"
      echo "+100000000 mouseto 510 189"   # destroys all data: Continue
      echo "+3000000 click"
      echo "+350000000 screen build/macworks-plus-complete.pbm"
      echo "+1 mouseto 357 231"           # Installation Complete: Continue
      echo "+3000000 click"
      echo "+150000000 mouseto 103 110"   # drag the System Folder
      echo "+500000 button down"
      echo "+3000000 mouseto 680 113"     # to the MW+ HardDisk icon
      echo "+3000000 button up"
      echo "+300000000 screen build/macworks-plus-copied.pbm"
      menu 183 123                        # Special > Shut Down
    } > build/macworks-plus-install.input
    # Run it, and check that it ended with Shut Down.
    rm -f "$PRAM"
    build/lisarun --double-sided --disk "$OUT/$BOOT" --hd "$HD" --pram "$PRAM" \
      --input build/macworks-plus-install.input --steps 2000000000 --fixed-clock 2>&1 \
      | grep -v '^input:' | tee build/macworks-plus-install.log
    grep -q 'powered off by the OS' build/macworks-plus-install.log ||
      { echo "macworks-plus.sh: the install did not end with Shut Down" >&2; exit 1; }
    # Start once from the new disk to get a picture of the Finder.
    echo "150000000 screen build/macworks-plus-finder.pbm" > build/macworks-plus-boot.input
    cp "$HD" build/macworks-plus-boot-hd.img
    build/lisarun --disk '' --boot-hd --hd build/macworks-plus-boot-hd.img \
      --input build/macworks-plus-boot.input --steps 150000010 --fixed-clock 2>&1 \
      | grep -v '^input:' | tail -2
    png build/macworks-plus-installer.pbm build/macworks-plus-complete.pbm \
      build/macworks-plus-copied.pbm build/macworks-plus-finder.pbm
    echo "MacWorks Plus is on $HD: scripts/macworks-plus.sh start"
    ;;

  start)
    [ -f "$HD" ] || { echo "no $HD: run scripts/macworks-plus.sh install first" >&2; exit 1; }
    exec build/lisarun --double-sided --pram "$PRAM" --disk '' --boot-hd --hd "$HD" --window "$@"
    ;;

  *)
    echo "usage: scripts/macworks-plus.sh floppy|install|start [options]" >&2
    exit 2
    ;;
esac
