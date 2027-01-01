#!/usr/bin/env bash
# tk-placeholders.sh NAME BASE OUT
#
# Make OUT, a copy of the ToolKit development disk BASE with the five
# placeholder text files tk-build.sh needs for an application NAME:
# U<NAME>2, U<NAME>, P<NAME>, M<NAME> and X<NAME>, copied in the
# Workshop's FILE-MGR from the Boxer sample's UBOXER2, UBOXER, PBOXER,
# MBOXER and XBOXER (UBOXER2 is 68K, room for a large second unit). The
# Workshop is then quit with Power_off so the disk is left clean.
#
#   scripts/tk-placeholders.sh SWBD build/toolkit-dev.img build/switchboard-base.img
#
# Further arguments SRC:DST replace that list, for an application whose
# files need other sizes, e.g. Stacks (USTACKS is over 12K and needs
# UBOXER2; USTACKS3 and 4 need the 72K URECIPES2):
#
#   scripts/tk-placeholders.sh STACKS build/toolkit-dev.img build/stacks-base.img \
#       UBOXER2:USTACKS2 UBOXER2:USTACKS URECIPES2:USTACKS3 URECIPES2:USTACKS4 \
#       PBOXER:PSTACKS MBOXER:MSTACKS XBOXER:XSTACKS
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
# The name of the application, the disks, and the pairs of files.
NAME=$1; BASE=$2; OUT=$3; shift 3
if [ $# -gt 0 ]; then PAIRS=("$@"); else
  PAIRS=("UBOXER2:U${NAME}2" "UBOXER:U$NAME" "PBOXER:P$NAME" "MBOXER:M$NAME" "XBOXER:X$NAME"); fi
cp "$BASE" "$OUT"; cp "${BASE%.img}.pram" "${OUT%.img}.pram"; chmod u+w "$OUT" "${OUT%.img}.pram"
SPEC=$(mktemp); INPUT=$(mktemp)
# F(ile-Mgr, and a C(opy for each pair.
{
  echo ws
  echo "type F"; echo "wait 10000000"
  for p in "${PAIRS[@]}"; do
    set -- ${p/:/ }
    echo "type C"; echo "wait 5000000"
    echo "type $1.TEXT\\n"; echo "wait 5000000"
    echo "type $2.TEXT\\n"; echo "wait 40000000"
  done
  echo "screen ${OUT%.img}-filemgr.pbm"
  echo "type Q"; echo "wait 10000000"
  echo "type Q"; echo "wait 10000000"; echo "type Y"; echo "wait 60000000"
  echo "type P"; echo "wait 60000000"
} > "$SPEC"
# Run it, and see whether all the files are there.
python3 -I scripts/lisa-script.py < "$SPEC" > "$INPUT"
build/lisarun --disk '' --hd "$OUT" --pram "${OUT%.img}.pram" --no-forcing \
    --input "$INPUT" --steps ${STEPS:-900000000} > "${OUT%.img}.log" 2>&1 || true
python3 -I scripts/pbm-to-png.py "${OUT%.img}-filemgr.pbm" || true
rm -f "$SPEC" "$INPUT"
grep -q "powered off" "${OUT%.img}.log" || { echo "$OUT: no clean power-off (${OUT%.img}.log)"; exit 1; }
for p in "${PAIRS[@]}"; do
  f=${p#*:}
  python3 -I scripts/lisafs.py ls "$OUT" | grep -qi "^$f[.]TEXT " || { echo "missing on $OUT: $f.TEXT"; exit 1; }
done
echo "$OUT: placeholders for $NAME"
