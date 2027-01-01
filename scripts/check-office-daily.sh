#!/usr/bin/env bash
# check-office-daily.sh - check that the Lisa Office System holds up for
# everyday use: a document saves, survives power-off and reopens; two
# applications run at once; a document prints (to a file).
#
#   scripts/check-office-daily.sh [APPS_HD]     (default build/apps-hd.img)
#
# Works on a copy, build/daily-hd.img, of a ProFile made by
# scripts/install-office-apps.sh (shut down cleanly). Three start-ups,
# each driven by a lisarun input script and ended with the power button:
#
#   1. Tear off LisaWrite Paper, open it, type a line, Save & Put Away.
#      Tear off LisaList Paper, open it, type two column titles, Show New
#      List, type two rows, Save & Put Away.
#   2. Open the saved list and put it away again. Open the saved LisaWrite
#      document and Print As Is, to a printer on serial
#      port A that saves what it is sent (lisarun --printer); Set Aside the
#      document; tear off LisaCalc Paper, open it and type two numbers; go
#      back to LisaWrite with the Desk menu, which lists both documents as
#      open, and type more; press the power button with both open.
#   3. Start up again: the desktop reopens the LisaWrite document that was
#      open at power-off, with both lines of text.
#
# Screens are saved as build/daily-*.pbm; the printed page is drawn as
# build/daily-print-1.png (scripts/imagewriter-to-png.py). The script
# fails if a start-up did not end with the OS turning the power off, or if
# nothing was printed. The screens are for a person to look at: the
# script does not read them.
#
# DAILY_ARGS adds lisarun options to every start-up (check-relocation.sh
# uses it for --reloc-check).
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

SRC=${1:-build/apps-hd.img}
HD=build/daily-hd.img
[ -f "$SRC" ] || { echo "no $SRC: run scripts/install-office-apps.sh first" >&2; exit 1; }
make -s build/lisarun

menu() {                    # menu X Y: pull down the menu at X, choose Y
  echo "+1 mouseto $1 8"
  echo "+1000000 button down"
  echo "+300000 mouseto $1 $2"
  echo "+3000000 button up"
}
open_selected() {           # File/Print, Open
  echo "+3000000 mouseto 0 0"
  menu 100 82
}
tear_off() {                # select the stationery pad at $1,$2, tear off, open
  echo "+1 mouseto $1 $2"
  echo "+300000 click"
  echo "+3000000 mouseto 0 0"
  menu 100 127              # File/Print, Tear Off Stationery
  echo "+20000000 mouseto 0 0"
  menu 100 82               # the new document is selected: Open
}
# The key events for a text.
type_text() { python3 -I scripts/lisa-type.py "$1"; }

run() {                     # run NAME [lisarun options]: script on stdin
  local name=$1; shift
  cat > "build/daily-$name.input"
  build/lisarun --disk '' --hd "$HD" --no-forcing --input "build/daily-$name.input" \
    --steps 1500000000 ${DAILY_ARGS:-} "$@" 2>&1 | grep -v '^input:' | tee "build/daily-$name.log"
  if ! grep -q '^powered off by the OS' "build/daily-$name.log"; then
    echo "check-office-daily: start-up $name did not end with the power off" >&2
    exit 1
  fi
}

# Work on a copy of the installed disk.
cp "$SRC" "$HD"

echo "== 1: write and save a LisaWrite document and a LisaList list"
{
  echo "60000000 mouseto 0 0"
  tear_off 70 60
  echo "+80000000 mouseto 300 100"
  echo "+300000 click"
  type_text "Hello from the emulated Lisa."
  echo "+3000000 screen build/daily-1-typed.pbm"
  echo "+1 mouseto 0 0"
  menu 100 67               # File/Print, Save & Put Away
  echo "+40000000 screen build/daily-1-saved.pbm"
  # LisaList: a new list opens with the insertion point in the first
  # column title, and Tab moves to the next. (A click on a title selects
  # the whole column, which takes no typing; a second click there gives
  # an insertion point.) After Show New List nothing is selected: click
  # in the first cell of the first row.
  echo "+1 mouseto 0 0"
  tear_off 190 107          # LisaList Paper
  echo "+80000000 mouseto 400 250"
  type_text $'Name\tYear'
  echo "+5000000 mouseto 0 0"
  menu 310 23               # List, Show New List
  echo "+30000000 mouseto 40 89"
  echo "+300000 click"
  echo "+5000000 mouseto 400 250"
  type_text $'Lisa\t1983\rMacintosh\t1984\r'
  echo "+5000000 screen build/daily-1-list.pbm"
  echo "+1 mouseto 0 0"
  menu 100 67               # File/Print, Save & Put Away
  echo "+40000000 power"
} | run 1

echo "== 2: reopen both, print the text, and run LisaCalc beside it"
rm -f build/daily-print.prn build/daily-print-*.png
{
  echo "60000000 mouseto 150 107" # the saved list, over its pad
  echo "+300000 click"
  open_selected
  echo "+100000000 screen build/daily-2-list.pbm"
  echo "+1 mouseto 0 0"
  menu 100 67               # File/Print, Save & Put Away
  echo "+40000000 mouseto 30 60"  # the saved document, over the pad
  echo "+300000 click"
  open_selected
  echo "+100000000 screen build/daily-2-reopened.pbm"
  echo "+1 mouseto 0 0"
  menu 100 127              # File/Print, Print As Is
  echo "+30000000 mouseto 0 0"
  menu 100 37               # File/Print, Set Aside
  echo "+30000000 mouseto 0 0"
  tear_off 305 158          # LisaCalc Paper
  echo "+80000000 mouseto 60 84"  # cell A1
  echo "+300000 click"
  echo "+5000000 mouseto 0 0"
  type_text $'1983\r1\r'
  echo "+20000000 mouseto 178 335"  # the set-aside LisaWrite document
  echo "+300000 click"
  open_selected
  echo "+100000000 mouseto 420 39"  # the end of the line
  echo "+300000 click"
  type_text " Two apps open."
  echo "+3000000 mouseto 35 8"      # Desk menu: both documents open
  echo "+1000000 button down"
  echo "+3000000 screen build/daily-2-two-apps.pbm"
  echo "+1 button up"
  echo "+3000000 power"
} | run 2 --printer build/daily-print.prn

echo "== 3: start up again"
{
  echo "60000000 mouseto 300 150"   # click in the reopened document
  echo "+300000 click"
  echo "+60000000 screen build/daily-3-restarted.pbm"
  echo "+1 power"
} | run 3

# Draw what was sent to the printer.
python3 -I scripts/imagewriter-to-png.py build/daily-print.prn build/daily-print
[ -f build/daily-print-1.png ] || { echo "check-office-daily: nothing was printed" >&2; exit 1; }
echo "check-office-daily: passed; look at build/daily-*.pbm and build/daily-print-1.png"
