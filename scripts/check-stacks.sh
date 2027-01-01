#!/usr/bin/env bash
# check-stacks.sh - the Stacks features that were written but not yet
# tried on the emulator: moving and resizing a part with the mouse,
# Delete Card, and saving a stack and reopening it after a restart.
#
#   scripts/check-stacks.sh [ST_IMG]     (default build/st.img)
#
# ST_IMG is the ToolKit development disk with Stacks built and installed
# (docs/worklog/2026-12-12-stacks.md, Building). Works on a copy,
# build/stacks-check.img. Two start-ups of the Office System:
#
#   1. Tear off Stacks Paper and open it; Objects > New Button; with the
#      Button tool (New Button chooses it) drag the button 100 dots right
#      and 50 down, then drag its corner 50 right and 25 down; Edit > New
#      Card twice and Delete Card once; put the number of cards in the
#      message box (2); Save & Put Away; press the power button.
#   2. Start up again, open the saved stack (it opens at the card it was
#      left on, card 2), Go > First, and put the number of cards and
#      button 1's rectangle in the message box.
#
# The script fails if the first start-up does not end with the OS
# turning the power off, or if the button is not drawn at its moved and
# resized place on card 1 after the restart. Screens: build/stacks-*.png.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# Work on a copy of the disk and its parameter memory.
SRC=${1:-build/st.img}
HD=build/stacks-check.img
[ -f "$SRC" ] || { echo "no $SRC: build Stacks first (docs/worklog/2026-12-12-stacks.md)" >&2; exit 1; }
make -s build/lisarun
cp "$SRC" "$HD"; cp "${SRC%.img}.pram" "${HD%.img}.pram"; chmod u+w "$HD" "${HD%.img}.pram"

menu() {                    # menu X Y: pull down the menu at X, choose Y
  echo "+1 mouseto $1 8"
  echo "+300000 button down"
  echo "+300000 mouseto $1 $2"
  echo "+3000000 button up"
}
drag() {                    # drag X0 Y0 X1 Y1
  echo "+1 mouseto $1 $2"
  echo "+300000 button down"
  echo "+300000 mouseto $3 $4"
  echo "+3000000 button up"
}
message() {                 # Go > Message, then type a line
  menu 212 128
  echo "+5000000 mouseto 300 300"
  python3 -I scripts/lisa-type.py "$1"$'\r' | sed '1s/^+[0-9]*/+3000000/'
}
start() {                   # the Environments window: Start (the Office System)
  echo "90000000 mouseto 548 224"
  echo "+300000 click"
}
run() {                     # run NAME STEPS: input on stdin
  cat > "build/stacks-$1.input"
  build/lisarun --disk '' --hd "$HD" --pram "${HD%.img}.pram" --no-forcing \
    --input "build/stacks-$1.input" --steps "$2" 2>&1 | grep -v '^input:' > "build/stacks-$1.log" || true
}

echo "== 1: make a stack, move and resize a button, add and delete cards, save"
{
  start
  echo "+70000000 mouseto 660 343"   # open the hard disk's window
  echo "+300000 click"
  echo "+200000 click"
  echo "+30000000 mouseto 70 60"     # Stacks Paper: tear off, open
  echo "+300000 click"
  echo "+3000000 mouseto 0 0"
  menu 100 127
  echo "+20000000 mouseto 0 0"
  menu 100 82
  echo "+100000000 mouseto 0 0"
  menu 378 113                       # Objects > New Button
  echo "+20000000 screen build/stacks-1-new-button.pbm"
  drag 233 140 333 190               # move it
  echo "+10000000 screen build/stacks-1-moved.pbm"
  drag 387 201 437 226               # its corner: resize it
  echo "+10000000 screen build/stacks-1-resized.pbm"
  menu 170 53                        # Edit > New Card, twice
  echo "+15000000 mouseto 0 0"
  menu 170 53
  echo "+15000000 mouseto 0 0"
  menu 170 68                        # Edit > Delete Card
  echo "+15000000 mouseto 0 0"
  message "put the number of cards"
  echo "+10000000 screen build/stacks-1-cards.pbm"
  echo "+1 mouseto 0 0"
  menu 100 67                        # File/Print > Save & Put Away
  echo "+60000000 screen build/stacks-1-saved.pbm"
  echo "+1 power"
} | run 1 700000000
# Without a clean end the second start-up would mean nothing.
grep -q '^powered off by the OS' build/stacks-1.log ||
  { echo "check-stacks: start-up 1 did not end with the power off" >&2; exit 1; }

echo "== 2: start up again and reopen the stack"
{
  start
  echo "+80000000 mouseto 36 60"     # the saved stack, left of its pad
  echo "+300000 click"
  echo "+3000000 mouseto 0 0"
  menu 100 82                        # Open
  echo "+120000000 mouseto 0 0"
  menu 212 38                        # Go > First
  echo "+15000000 mouseto 0 0"
  message "put the number of cards && the left of button 1 && the top of button 1 && the width of button 1 && the height of button 1"
  echo "+10000000 screen build/stacks-2-reopened.pbm"
} | run 2 600000000

python3 -I scripts/pbm-to-png.py build/stacks-*.pbm > /dev/null
# Look for the button's outline on the last screen.
python3 -I - <<'PY'
import re, sys
data = open('build/stacks-2-reopened.pbm', 'rb').read()
m = re.match(rb'P4\s+(\d+)\s+(\d+)\s', data)
w, h = int(m.group(1)), int(m.group(2))
bits = data[m.end():]
stride = (w + 7) // 8
def black(x, y):
    return bits[y * stride + x // 8] & (0x80 >> (x % 8)) != 0
# The button after the move and the resize: about x 281-437, y 180-226
# (the card's 448 x 224 area starts at 10, 41). Its outline is a dotted
# frame while the Button tool is not chosen, so count dots along the top
# and left edges near where they should be.
def edge(points):
    return max(sum(black(x, y) for x, y in pts) for pts in points)
top = edge([[(x, y) for x in range(290, 430)] for y in range(178, 184)])
left = edge([[(x, y) for y in range(184, 224)] for x in range(278, 284)])
moved_from = edge([[(x, y) for x in range(185, 280)] for y in range(128, 134)])
print('button outline dots: top %d, left %d; at the old place %d' % (top, left, moved_from))
if top < 30 or left < 10 or moved_from > 10:
    sys.exit('check-stacks: the button is not where it was moved and resized to')
PY
echo "check-stacks: passed; look at build/stacks-*.png (the message box on stacks-1-cards and stacks-2-reopened)"
