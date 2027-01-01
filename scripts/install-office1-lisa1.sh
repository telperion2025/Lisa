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
# Name a master tool disk (LisaDraw t021_Lisa_Draw.dc42) as master:PATH:
# the installer then asks "The Lisa is about to make the first copy of
# ...", and the script clicks Copy. The copy is tied to the emulated
# Lisa's serial number (lisarun --serial; see docs/worklog/2026-12-11-
# master-tool-first-copy.md).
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
# Environments window, opens the ProFile's window, makes it full size and
# lists it by date (build/office1-profile.pbm: the tools and documents
# copied; the desktop places a master tool's icons outside the window, so
# the list is the view that shows them). When the last EXTRA is a master
# tool disk, it tears off a sheet of the tool's stationery and opens it
# (build/office1-tool.pbm: the copied tool running). Then it presses the
# power button.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# Where the Twiggy images are, the disk to make, and more diskettes to copy.
TW=${1:?usage: scripts/install-office1-lisa1.sh TWIGGY_DIR [HD_IMAGE [EXTRA ...]]}
HD=${2:-build/office1-hd.img}
shift
[ $# -gt 0 ] && shift
for x in "$@"; do [ -f "${x#master:}" ] || { echo "no ${x#master:}" >&2; exit 1; }; done
make -s build/lisarun

# The installer writes on its own diskettes: work on writable copies (the
# originals may be read-only files).
for d in t001_Office_System_I t008_Office_System_II; do
  cp -f "$TW/$d.dc42" "build/install-$d.dc42"; chmod u+w "build/install-$d.dc42"
done

# The clicks of the installation.
SCRIPT=build/install-office1.input
{
  echo "250000000 mouseto 600 180"     # Install
  echo "+500000 click"
  echo "+60000000 insert-lower build/install-t008_Office_System_II.dc42"
  echo "+1 mouseto 600 118"            # Continue
  echo "+500000 click"
  echo "+80000000 mouseto 603 118"     # OK: the startup software is installed
  echo "+500000 click"
  for x in "$@"; do
    echo "+30000000 insert-lower ${x#master:}"   # the copy starts by itself
    if [ "${x#master:}" != "$x" ]; then
      echo "+60000000 mouseto 604 160" # Copy: make the first copy
      echo "+500000 click"
    fi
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
# Every further diskette takes time.
STEPS=$((600000000 + 250000000 * $#))

LOG=build/install-office1.log
# Install, and make sure that it ended properly.
rm -f "$HD"
build/lisarun --lisa1 --disk build/install-t001_Office_System_I.dc42 --hd "$HD" --input "$SCRIPT" \
  --steps "$STEPS" --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
grep -q '^powered off by the OS' "$LOG" || {
  echo "install-office1-lisa1: the installer did not turn the Lisa off" >&2; exit 1; }

echo "installed onto $HD; starting up from it:"
# Where the desktop puts the ProFile icon depends on what was installed, so
# a first start-up saves the desktop and the script looks for the icon's
# "ProFile" label in it, then starts up again and opens it there.
printf '200000000 mouseto 548 223\n+500000 click\n+150000000 screen build/office1-desktop.pbm\n+1 power\n' \
  > build/boot-office1-desktop.input
LOG=build/boot-office1.log
build/lisarun --lisa1 --hd "$HD" --boot-hd --input build/boot-office1-desktop.input \
  --steps 700000000 --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
grep -q '^powered off by the OS' "$LOG" || {
  echo "install-office1-lisa1: the start-up from $HD did not end with the power off" >&2; exit 1; }
ICON=$(python3 -I - build/office1-desktop.pbm <<'PY'
import sys
LABEL = ['..........................#.............',   # "ProFile", 7 rows
         '.####..............#####.....##.........',
         '.#...#.##.##..###..#.....##...#...###...',
         '.#...#..##...#...#.####...#...#..#...#..',
         '.####...#....#...#.#......#...#..#####..',
         '.#......#....#...#.#......#...#..#......',
         '.#.....###....###..#.....###.###..####..']
d = open(sys.argv[1], 'rb').read()
fields, pos = [], 0
while len(fields) < 3:
    while d[pos:pos + 1].isspace(): pos += 1
    end = pos
    while not d[end:end + 1].isspace(): end += 1
    fields.append(d[pos:end]); pos = end
w, h = int(fields[1]), int(fields[2]); data = d[pos + 1:]; stride = (w + 7) // 8
px = lambda x, y: (data[y * stride + x // 8] >> (7 - x % 8)) & 1
want = [[c == '#' for c in row] for row in LABEL]
for y in range(h - 7):
    for x in range(w - 40):
        for inv in (0, 1):
            if all(px(x + i, y + j) ^ inv == want[j][i] for j in range(7) for i in range(40)):
                print(x + 20, y - 12)   # the icon is just above its label
                sys.exit(0)
sys.exit('no ProFile icon on the desktop')
PY
)
# Where the icon is, and the last of the further diskettes.
read -r ICONX ICONY <<< "$ICON"
LAST=${!#:-}
# The second start-up, with the clicks for that place.
{
  echo "200000000 mouseto 548 223"     # Start
  echo "+500000 click"
  echo "+200000000 mouseto $ICONX $ICONY" # the ProFile icon
  echo "+1000000 click"
  echo "+20000000 mouseto 60 8"        # File/Print, Open
  echo "+1000000 button down"
  echo "+1000000 mouseto 60 83"
  echo "+3000000 button up"
  echo "+50000000 mouseto 150 210"     # drag the window to the top
  echo "+300000 button down"
  echo "+300000 mouseto 150 40"
  echo "+3000000 button up"
  echo "+30000000 mouseto 568 137"     # and make it full size
  echo "+300000 button down"
  echo "+300000 mouseto 712 330"
  echo "+3000000 button up"
  echo "+30000000 mouseto 190 8"       # View, Chronological: every object
  echo "+300000 button down"           # listed, newest first
  echo "+300000 mouseto 220 57"
  echo "+300000 button up"
  echo "+40000000 screen build/office1-profile.pbm"
  if [ "${LAST#master:}" != "$LAST" ]; then
    # The last extra disk was a master tool: its stationery pad is the
    # newest object. Tear off a sheet and open it: the copied tool runs.
    echo "+1 mouseto 25 88"
    echo "+300000 click"
    echo "+20000000 mouseto 60 8"      # File/Print, Tear Off Stationery
    echo "+1000000 button down"
    echo "+1000000 mouseto 60 113"
    echo "+3000000 button up"
    echo "+40000000 mouseto 60 8"      # File/Print, Open
    echo "+1000000 button down"
    echo "+1000000 mouseto 60 83"
    echo "+3000000 button up"
    echo "+250000000 screen build/office1-tool.pbm"
  fi
  echo "+1 power"
} > build/boot-office1.input
build/lisarun --lisa1 --hd "$HD" --boot-hd --input build/boot-office1.input \
  --steps 1600000000 --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
grep -q '^powered off by the OS' "$LOG" || {
  echo "install-office1-lisa1: the start-up from $HD did not end with the power off" >&2; exit 1; }
