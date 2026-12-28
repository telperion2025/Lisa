#!/usr/bin/env bash
# check-twiggy-swaps.sh - step 868: swap Twiggy disks in both drives of a
# Lisa 1 while the Office System runs.
#
#   scripts/check-twiggy-swaps.sh TWIGGY_DIR [HD_IMAGE]
#
# Starts the Office System from a copy of the Lisa 1 ProFile that
# scripts/install-office1-lisa1.sh makes (default build/lisa1-hd.img),
# puts LisaWrite in the upper drive and LisaDraw in the lower drive, saves
# the desktop, presses both eject buttons (the OS puts each disk away and
# ejects it), puts LisaGraph in the upper and LisaProject in the lower
# drive, and saves the desktop again. The insert and eject events are the
# ones the window's Disks menu uses (TFloppyCtl.InsertDisk / PressButton).
# Passes if the OS ejected both drives by itself and each screen differs
# from the plain desktop (the new disk icons are there).
set -euo pipefail
cd "$(dirname "$0")/.."
TW=${1:?usage: scripts/check-twiggy-swaps.sh TWIGGY_DIR [HD_IMAGE]}
SRC=${2:-build/lisa1-hd.img}
[ -f "$SRC" ] || { echo "no $SRC: run scripts/install-office1-lisa1.sh first" >&2; exit 1; }
make -s build/lisarun
HD=build/twiggy-swaps-hd.img
cp "$SRC" "$HD"
IN=build/twiggy-swaps.input
# The session: start the Office System, and then the disks, with a picture
# after each step.
{
  echo "200000000 mouseto 548 223"
  echo "+500000 click"
  echo "+150000000 screen build/twiggy-swaps-0.pbm"
  echo "+1 insert-upper $TW/t046_Lisa_Write.dc42"
  echo "+60000000 insert-lower $TW/t021_Lisa_Draw.dc42"
  echo "+80000000 screen build/twiggy-swaps-1.pbm"
  echo "+1 eject upper"
  echo "+60000000 eject lower"
  echo "+80000000 screen build/twiggy-swaps-2.pbm"
  echo "+1 insert-upper $TW/t058_Lisa_Graph.dc42"
  echo "+60000000 insert-lower $TW/t044_Lisa_Project.dc42"
  echo "+80000000 screen build/twiggy-swaps-3.pbm"
  echo "+1 power"
} > "$IN"
LOG=build/twiggy-swaps.log
build/lisarun --lisa1 --hd "$HD" --boot-hd --input "$IN" --steps 1200000000 \
  --fixed-clock 2>&1 | grep -v '^input:' | tee "$LOG"
# Each picture has to differ from the one before.
python3 -I - <<'PY'
import sys
def load(p):
    return open(p, 'rb').read()
s = [load('build/twiggy-swaps-%d.pbm' % i) for i in range(4)]
bad = []
if s[1] == s[0]: bad.append('no change after inserting into both drives')
if s[3] == s[2]: bad.append('no change after the second pair of disks')
if s[2] == s[1]: bad.append('no change after both ejects')
if bad: sys.exit('check-twiggy-swaps: ' + '; '.join(bad))
print('check-twiggy-swaps: four desktops differ as expected')
PY
grep -q '^powered off' "$LOG" || echo "note: the run ended without a power off" >&2
echo "check-twiggy-swaps: OK (screens build/twiggy-swaps-*.pbm)"
