#!/usr/bin/env bash
# check-relocation.sh - memory-relocation sanity under the MMU, with the
# maps observed (roadmap step 596).
#
#   scripts/check-relocation.sh [APPS_HD]     (default build/apps-hd.img)
#
# Runs the everyday Office session of check-office-daily.sh (three
# start-ups: documents saved, printed, two applications at once, so the
# OS starts, swaps and moves processes and grows their segments) with
# lisarun --reloc-check, which watches every MMU register write. Each
# time the OS leaves setup mode with a process context (1 to 3) selected, that context must
# hold together: no RAM segment past the end of the RAM fitted, no two
# writable segments of one context on the same bytes unless they are one
# segment, and no process writing to an empty RAM socket. The script
# fails on a segment past the end of RAM or a write to an empty socket.
# Overlapping writable segments are listed but do not fail it: the
# everyday session shows one, once, in its first start-up (a process's
# 4-page segment 118 inside the top of its stack, segment 123, whose
# origin $FFC wraps round the 2 MB bus), and whether the OS means that
# is not known [TBD: compare with LisaEm].
#
# lisarun also counts segments mapped to a new place and how many have
# the old place's bytes at that moment. That count is for reading only:
# a new place is also how a new process appears, and the OS writes into
# the stack and system data of a process that is not running, so the
# bytes need not match.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# Run the everyday session with the check switched on, and then read the
# results from its logs.
DAILY_ARGS=--reloc-check scripts/check-office-daily.sh "$@"
fail=0
for n in 1 2 3; do
  line=$(grep '^map check:' "build/daily-$n.log" || true)
  moved=$(grep '^relocation check:' "build/daily-$n.log" || true)
  echo "start-up $n: $line"
  echo "  $moved"
  # Zero in the two places that count, whatever the number of overlaps is.
  case "$line" in
    *"; 0 segments past the end of RAM, "*" pairs of overlapping writable segments, 0 writes to empty RAM sockets")
      grep -A40 '^map check:' "build/daily-$n.log" | grep 'overlap$' || true ;;
    *) fail=1; grep -A40 '^map check:' "build/daily-$n.log" | sed -n '2,41p' ;;
  esac
done
[ $fail = 0 ] || { echo "check-relocation: FAILED" >&2; exit 1; }
echo "check-relocation: passed"
