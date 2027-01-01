#!/usr/bin/env bash
# tk-build.sh APPDIR NAME BASE OUT
#
# Build a Lisa ToolKit application from host source files and install it
# on the Office desktop.
#
#   APPDIR  folder of host text files U<NAME>.TEXT, U<NAME>2.TEXT (and
#           U<NAME>3.TEXT and on, if the unit includes them),
#           M<NAME>.TEXT, P<NAME>.TEXT and X<NAME>.TEXT (LF line ends)
#   NAME    the name TK/MAKE takes, e.g. DARK
#   BASE    a ToolKit development disk (build/toolkit-dev.img or a copy)
#           that already holds .TEXT files of those five names, each at
#           least as large as the new text (lisafs.py puttext never
#           allocates; make them once with FILE-MGR Copy in the Workshop)
#   OUT     the disk to write; OUT.pram goes with it
#
# Runs <TK/MAKE(NAME) in the Workshop, then quits and powers off through
# the OS so the disk boots again. The compiler's listing is ERRORS.TEXT on
# the disk: scripts/lisafs.py get OUT ERRORS.TEXT and drop the first 1024
# bytes to read it.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
# What to build, and the disks.
DIR=$1; NAME=$2; BASE=$3; OUT=$4
cp "$BASE" "$OUT"; cp "${BASE%.img}.pram" "${OUT%.img}.pram"; chmod u+w "$OUT" "${OUT%.img}.pram"
# U<NAME>3.TEXT and on, when the unit includes more files
EXTRA=""
for n in 3 4 5 6 7 8 9; do [ -f "$DIR/U${NAME}$n.TEXT" ] && EXTRA="$EXTRA U${NAME}$n"; done
# Put the sources on the disk, over the files with the same names.
for f in U$NAME U${NAME}2 $EXTRA P$NAME M$NAME X$NAME; do
    python3 -I scripts/lisafs.py puttext "$OUT" $f.TEXT "$DIR/$f.TEXT"
done
# What to type in the Workshop: R(un the exec file that compiles, and
# afterwards Q(uit and P(ower off.
SPEC=$(mktemp); INPUT=$(mktemp)
printf '%s\n' ws "type R" "wait 10000000" "type <TK/MAKE($NAME)\\n" \
    "wait ${BUILDWAIT:-700000000}" "screen ${OUT%.img}-make.pbm" \
    "type Q" "wait 10000000" "type Y" "wait 60000000" "type P" "wait 60000000" > "$SPEC"
python3 -I scripts/lisa-script.py < "$SPEC" > "$INPUT"
# Run it.
build/lisarun --disk '' --hd "$OUT" --pram "${OUT%.img}.pram" --no-forcing \
    --input "$INPUT" --steps ${STEPS:-1100000000} > "${OUT%.img}.log" 2>&1 || true
python3 scripts/pbm-to-png.py "${OUT%.img}-make.pbm"
rm -f "$SPEC" "$INPUT"
grep -q "powered off" "${OUT%.img}.log" && echo "$OUT: built and powered off" || { echo "$OUT: no clean power-off"; exit 1; }
