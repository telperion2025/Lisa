#!/usr/bin/env bash
# check-lisa1-roms.sh - start a Lisa 1 (two Twiggy drives, I/O ROM 40)
# from the Office System 1.0 Twiggy with each boot ROM dump in
# images/roms/lisa: the M5 "Lisa1 unit: ROM variant N loads" steps.
#
#   scripts/check-lisa1-roms.sh [TWIGGY_DIR]
#
# TWIGGY_DIR holds t001_Office_System_I.dc42 (default
# ~/mirrors/bitsavers-lisa/bits/twiggy). Every ROM runs unforced
# (--no-forcing), 80 million steps, no hard disk.
#
# Expected: H (Lisa 2, last), B (Lisa 1) and F (Lisa 2) pass their own
# checksum and self-tests, boot the upper Twiggy and reach the Office
# System 1.0 installer (it asks for a ProFile): over 800 sectors read and
# the CPU outside the ROM. C and D: the dumps fail the ROM's own checksum
# (C loops in it, D halts at $FE00C8) and read no sector; the bytes are
# bad, not the emulator (docs/worklog/2026-12-10-lisa1-twiggy.md). F_old
# is the same bytes as F.
#
# Screens go to build/lisa1-roms/ROM.png.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

TWIGGY_DIR=${1:-$HOME/mirrors/bitsavers-lisa/bits/twiggy}
DISK=$TWIGGY_DIR/t001_Office_System_I.dc42
[ -f "$DISK" ] || { echo "no $DISK" >&2; exit 2; }
[ -n "${LISARUN_NOBUILD:-}" ] || make -s build/lisarun
OUT=build/lisa1-roms
mkdir -p "$OUT"
# On a writable copy: a read-only image is a write-protected disk, and the
# Office System does not start from one.
cp "$DISK" "$OUT/twiggy.dc42"; chmod u+w "$OUT/twiggy.dc42"; DISK=$OUT/twiggy.dc42

# One start for each ROM, and one line in the table: how many sectors it read,
# and where the processor was at the end.
fail=0
printf '%-4s %-8s %8s %8s  %s\n' ROM EXPECT SECTORS PC RESULT
for rom in H B F C D; do
  build/lisarun --model lisa1 --boot-rom $rom --no-forcing --disk "$DISK" --fixed-clock \
    --steps 80000000 --screen "$OUT/$rom.pbm" > "$OUT/$rom.log" 2>&1 || true
  python3 scripts/pbm-to-png.py "$OUT/$rom.pbm" "$OUT/$rom.png" >/dev/null 2>&1 || true
  sectors=$(sed -n 's/^floppy controller: [0-9]* commands, \([0-9]*\) sectors read.*/\1/p' "$OUT/$rom.log")
  pc=$(sed -n 's/.* PC=\([0-9A-F]*\) .*/\1/p' "$OUT/$rom.log" | tail -1)
  case $rom in
    # In the ROM at the end means that it did not start anything.
    H|B|F) expect=boots
       if [ "${pc:0:2}" != FE ] && [ "${sectors:-0}" -ge 800 ]; then result=ok; else result=FAIL; fi ;;
    *) expect=bad-dump
       if [ "${pc:0:2}" = FE ] && [ "${sectors:-0}" -eq 0 ]; then result=ok; else result=FAIL; fi ;;
  esac
  [ "$result" = ok ] || fail=1
  printf '%-4s %-8s %8s %8s  %s\n' $rom $expect "${sectors:-?}" "${pc:-?}" $result
done
if [ $fail = 0 ]; then echo "check-lisa1-roms: passed"; else echo "check-lisa1-roms: FAILED"; exit 1; fi
