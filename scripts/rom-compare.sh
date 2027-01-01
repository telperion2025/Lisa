#!/usr/bin/env bash
# rom-compare.sh - test S2 of docs/synthetic-roms.md: run each start-up in
# tests/rom-golden/ again on boot ROM REV (default S, the replacement) and
# compare its hand-off at $20000 with the golden snapshot
# (scripts/rom-compare.py). With REV H (or 3A for the Mac XL file) it
# checks the harness itself against the ROMs that made the files.
#
#   scripts/rom-compare.sh [REV] [NAME ...]     (NAME: a file in tests/rom-golden, no .snap)
#
# UPDATE=1 with REV H writes each golden file again from this run, for a
# change to the machine itself (2026-12-20: RAM at $80000). Check the diff.
#
# Each run's trace and snapshot go to build/romcompare/REV-NAME.log*, its
# report to build/romcompare/REV-NAME.txt. STEPS caps each run (default
# 120000000); the hand-off comes long before. Needs the disk images
# check-models.sh and check-lisa1-roms.sh make (docs/running.md).
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -uo pipefail
cd "$(dirname "$0")/.."
# The ROM to test, and the runs to do.
REV=${1:-S}; shift || true
NAMES=("$@")
if [ ${#NAMES[@]} -eq 0 ]; then
  for f in tests/rom-golden/*.snap; do NAMES+=("$(basename "$f" .snap)"); done
fi
make -s build/lisarun || exit 1
OUT=build/romcompare
mkdir -p "$OUT"
fails=0
# One run after the other.
for name in "${NAMES[@]}"; do
  golden=tests/rom-golden/$name.snap
  rev=$REV
  [ "$REV" = H ] && [[ $name == 3A-* ]] && rev=3A
  # the golden's command line, with this ROM and a step cap
  eval "set -- $(head -1 "$golden" | sed 's/^lisarun //')"
  args=() skip=0
  for a in "$@"; do
    if [ $skip = 1 ]; then skip=0; continue; fi
    case $a in --steps|--boot-rom|--screen) skip=1; continue ;; --macxl) continue ;; esac
    args+=("$a")
  done
  log=$OUT/$rev-$name.log
  rm -f "$log" "$log".snap*
  # The same run with this ROM.
  build/lisarun "${args[@]}" --boot-rom "$rev" --steps "${STEPS:-120000000}" \
      --rom-trace "$log" > "$OUT/$rev-$name.out" 2>&1
  # the card-then-profile file is the second hand-off of its run
  snap=$log.snap1
  [[ $name == *card-then-profile ]] && snap=$log.snap2
  if [ ! -f "$snap" ]; then
    echo "FAIL $name: no hand-off (see $OUT/$rev-$name.out)"
    fails=$((fails + 1)); continue
  fi
  if [ "${UPDATE:-}" = 1 ]; then
    [ "$REV" = H ] || { echo "UPDATE=1 is for the original ROMs (REV H)" >&2; exit 2; }
    { head -1 "$golden"; cat "$snap"; } > "$golden.new" && mv "$golden.new" "$golden"
    echo "updated $name"; continue
  fi
  # Compare, and show what has to be the same and is not.
  if python3 scripts/rom-compare.py "$golden" "$snap" > "$OUT/$rev-$name.txt"; then
    echo "pass $name"
  else
    echo "FAIL $name:"; grep '^MUST' "$OUT/$rev-$name.txt" | sed 's/^/  /'
    fails=$((fails + 1))
  fi
done
echo "$fails of ${#NAMES[@]} failed"
[ $fails = 0 ]
