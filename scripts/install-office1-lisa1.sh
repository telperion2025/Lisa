#!/usr/bin/env bash
# install-office1-lisa1.sh - on an emulated Lisa 1, install the Lisa Office
# System 1.0 from its two Twiggy diskettes onto a blank 5 MB ProFile, then
# start it up from the ProFile.
#
#   scripts/install-office1-lisa1.sh TWIGGY_DIR [HD_IMAGE [EXTRA ...]]
#
# TWIGGY_DIR holds the bitsavers Twiggy images (bits/Apple/Lisa/twiggy):
# t001_Office_System_I.dc42 and t008_Office_System_II.dc42. HD_IMAGE
# defaults to build/office1-hd.img. Each EXTRA is another Twiggy image
# with documents and/or tools, such as t046_Lisa_Write.dc42 (LisaWrite
# Master, which is not a master tool disk), to copy onto the ProFile.
# Master tool disks (LisaDraw t021) do not install this way yet: after
# Copy at "make the first copy" the installer waits until the next key or
# click, which then stops the copy (see docs/worklog/2026-12-11-lisalist-
# lisa1-extras.md).
#
# The machine boots disk 1 from the upper drive (the boot forcing starts up
# from drive 1 on a Lisa 1). The script clicks Install, puts disk 2 in the
# lower drive when the installer asks for it and clicks Continue, then OK
# at "The startup software has been installed". When the installer asks
# for "another diskette with documents and/or tools", the script puts each
# EXTRA in the lower drive: inserting it starts the copy, and when the copy
# is done the installer ejects it and asks again. Then it clicks Done, Finished in the installer's
# menu and Off, which shuts the Lisa down and leaves the ProFile clean.
#
# Then it starts the Lisa up from the ProFile, clicks Start in the
# Environments window, opens the ProFile's window
# (build/office1-profile.pbm: the tools and documents copied) and presses
# the power button.
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

TW=${1:?usage: scripts/install-office1-lisa1.sh TWIGGY_DIR [HD_IMAGE [EXTRA ...]]}
HD=${2:-build/office1-hd.img}
shift
[ $# -gt 0 ] && shift
for x in "$@"; do [ -f "$x" ] || { echo "no $x" >&2; exit 1; }; done
make -s build/lisarun

SCRIPT=build/install-office1.input
{
  echo "250000000 mouseto 600 180"     # Install
  echo "+500000 click"
  echo "+60000000 insert-lower $TW/t008_Office_System_II.dc42"
  echo "+1 mouseto 600 118"            # Continue
  echo "+500000 click"
  echo "+80000000 mouseto 603 118"     # OK: the startup software is installed
  echo "+500000 click"
  for x in "$@"; do
    echo "+30000000 insert-lower $x"   # the copy starts by itself
    echo "+150000000 mouseto 600 70"
  done
  echo "+30000000 mouseto 600 70"      # Done: no more diskettes
  echo "+500000 click"
  echo "+40000000 mouseto 600 70"      # Finished
  echo "+500000 click"
  echo "+30000000 screen build/office1-install-done.pbm"
  echo "+1 mouseto 600 70"             # Off
  echo "+500000 click"
} > "$SCRIPT"
STEPS=$((600000000 + 180000000 * $#))

LOG=build/install-office1.log
rm -f "$HD"
build/lisarun --lisa1 --disk "$TW/t001_Office_System_I.dc42" --hd "$HD" --input "$SCRIPT" \
  --steps "$STEPS" --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
grep -q '^powered off by the OS' "$LOG" || {
  echo "install-office1-lisa1: the installer did not turn the Lisa off" >&2; exit 1; }

echo "installed onto $HD; starting up from it:"
cat > build/boot-office1.input <<'EOF'
200000000 mouseto 548 223
+500000 click
+150000000 screen build/office1-desktop.pbm
+50000000 mouseto 690 318
+1000000 click
+20000000 mouseto 60 8
+1000000 button down
+1000000 mouseto 60 83
+3000000 button up
+100000000 screen build/office1-profile.pbm
+1 power
EOF
LOG=build/boot-office1.log
build/lisarun --lisa1 --hd "$HD" --boot-hd --input build/boot-office1.input \
  --steps 700000000 --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
grep -q '^powered off by the OS' "$LOG" || {
  echo "install-office1-lisa1: the start-up from $HD did not end with the power off" >&2; exit 1; }
