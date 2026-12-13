#!/usr/bin/env bash
# macworks-plus.sh - install MacWorks Plus 1.0 (Sun Remarketing, 1988) on
# a Lisa 2/5's ProFile by swapping floppies, then start up from it.
#
#   scripts/macworks-plus.sh [DISK_DIR [HD_IMAGE]]
#
# DISK_DIR holds macworksplus_boot_1988_400k.dc42 and
# macworksplus_1.0.1_install_198808_800k.dc42 (bitsavers bits/macworksPlus;
# default $MACWORKS_PLUS_DISKS or ~/mirrors/bitsavers-lisa/bits/macworksPlus).
# The install disk is 800K, so the Lisa gets the double-sided Sony drive
# (--double-sided, Sun's 800K upgrade).
#
# Headless, about eight minutes. The steps are what a person does in the
# window, with the same insert event as the window's Disks menu:
#   1. start from the 400K boot disk: MacWorks Plus loads, ejects it and
#      asks for a Mac disk;
#   2. put in the 800K install disk: the Finder comes up;
#   3. open MW+Install, choose Internal Hard Disk, Continue past the
#      warning: "Installation Complete!", Continue;
#   4. drag the install disk's System Folder onto the new MW+ HardDisk,
#      then Special > Shut Down;
#   5. start again from the ProFile alone: the Finder with MW+ HardDisk.
# Screens go to build/macworks-plus-*.png. Fails if a run does not end as
# expected or the last start-up shows no Finder menu bar.
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=${1:-${MACWORKS_PLUS_DISKS:-$HOME/mirrors/bitsavers-lisa/bits/macworksPlus}}
HD=${2:-build/macworks-plus-hd.img}
BOOT=$DIR/macworksplus_boot_1988_400k.dc42
INST=$DIR/macworksplus_1.0.1_install_198808_800k.dc42
for f in "$BOOT" "$INST"; do
  [ -f "$f" ] || { echo "macworks-plus: no $f" >&2; exit 1; }
done
make -s build/lisarun
W=build/macworks-plus
mkdir -p "$W"
cp "$BOOT" "$W/boot.dc42"; cp "$INST" "$W/install.dc42"
chmod u+w "$W/boot.dc42" "$W/install.dc42"
rm -f "$HD"
menu() {                    # menu X Y: pull down the Mac menu at X, choose Y
  echo "+1 mouseto $1 9"
  echo "+200000 button down"
  echo "+3000000 mouseto $(($1 + 17)) $2"
  echo "+500000 button up"
}
{
  echo "100000000 insert $W/install.dc42"   # the Mac disk it asks for
  echo "+330000000 mouseto 92 200"           # MW+Install, selected
  echo "+200000 click"
  echo "+2000000 mouseto 0 0"
  menu 52 43                                 # File > Open
  echo "+150000000 mouseto 253 166"          # Internal Hard Disk
  echo "+200000 click"
  echo "+100000000 mouseto 510 189"          # destroys all data: Continue
  echo "+200000 click"
  echo "+350000000 screen $W/1-complete.pbm"  # Installation Complete!
  echo "+1 mouseto 357 231"                  # Continue
  echo "+200000 click"
  echo "+150000000 mouseto 150 204"          # drag the System Folder
  echo "+500000 button down"
  echo "+2000000 mouseto 680 112"            # to the MW+ HardDisk icon
  echo "+2000000 button up"
  echo "+250000000 screen $W/2-copied.pbm"
  menu 183 123                               # Special > Shut Down
} > "$W/install.input"
LOG=$W/install.log
build/lisarun --model 2/5 --double-sided --disk "$W/boot.dc42" --hd "$HD" \
  --input "$W/install.input" --steps 2200000000 --fixed-clock 2>&1 \
  | grep -v '^input:' | tee "$LOG"
grep -q '^powered off by the OS' "$LOG" || {
  echo "macworks-plus: the install run did not end with Shut Down" >&2; exit 1; }
echo "200000000 screen $W/3-hd-start.pbm" > "$W/start.input"
LOG=$W/start.log
build/lisarun --model 2/5 --hd "$HD" --boot-hd --input "$W/start.input" \
  --steps 200000001 --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
for s in 1-complete 2-copied 3-hd-start; do
  python3 -I scripts/pbm-to-png.py "$W/$s.pbm"
  mv "$W/$s.png" "build/macworks-plus-$s.png"
done
python3 -I - "$W/3-hd-start.pbm" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
# P4 720x364: the Mac menu bar is rows 0-19, white with black text; the
# Lisa OS or a "?" disk screen has no such bar. Count black dots in row 10.
hdr_end = d.index(b'\n', d.index(b'\n') + 1) + 1
row = d[hdr_end + 10 * 90: hdr_end + 11 * 90]
black = sum(bin(b).count('1') for b in row)
white_rows = all(d[hdr_end + r * 90: hdr_end + (r + 1) * 90].count(0) > 60 for r in (2, 18))
if not (white_rows and 20 < black < 400):
    sys.exit('macworks-plus: no Finder menu bar after starting from the hard disk')
print('macworks-plus: the Finder came up from the hard disk')
PY
echo "macworks-plus: OK (MacWorks Plus on $HD)"
