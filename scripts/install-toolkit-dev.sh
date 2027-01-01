#!/usr/bin/env bash
# install-toolkit-dev.sh - make a ProFile with the Office System 3.0, the
# Workshop 3.0 and the Lisa ToolKit 3.0 on it: the disk native Office
# System applications are built on.
#
#   scripts/install-toolkit-dev.sh [HD_IMAGE]   (default build/toolkit-dev.img;
#                                                its parameter memory goes to
#                                                the same name with .pram)
#
# 1. The Office System (install-office.sh, TOSEC disks).
# 2. The Workshop over it with Don't Erase. The order matters: the Office
#    System's installer puts packed copies of SYS1LIB, IOSPASLIB and the
#    others (no linker information) over the Workshop's, after which the
#    Workshop cannot link; the Workshop's installer puts its full ones back,
#    and the Office System runs with them.
# 3. The ToolKit's five disks, each with its own *Install exec file run
#    from the Workshop (all defaults: TKLIB, TK2LIB, the exec files in TK/,
#    the samples on the boot volume), each disk unmounted afterwards.
# 4. InstallTool.Obj from Workshop disk 8, which TK/MAKE runs to put a
#    built tool on the Office desktop.
# The Workshop is quit with Power_off, so the disk is left clean.
#
# Disks: ~/mirrors/bitsavers-lisa/bits/{workshop_3.0,toolkit_3.0} (as
# install-workshop.sh) and images/disks/Apple_Lisa_TOSEC_2012_04_23.zip.
# The disk files must be writable: lisarun write-protects a read-only
# image, and the Workshop's installer then stops with 10707 ("Cannot
# initialize the File System volume"). An rsync mirror keeps them
# read-only; set LISA_BITS to a folder of writable copies.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The disk to make, and the diskettes for it.
HD=${1:-build/toolkit-dev.img}
PRAM=${HD%.img}.pram
WS="${LISA_BITS:-$HOME/mirrors/bitsavers-lisa/bits}/workshop_3.0"
TK="${LISA_BITS:-$HOME/mirrors/bitsavers-lisa/bits}/toolkit_3.0"
TAG=$(basename "$HD" .img)

# The Office System's disk and the unpacked diskettes come from two other
# scripts.
make -s build/lisarun
[ -f build/office-hd.img ] || scripts/install-office.sh build/office-hd.img >/dev/null
[ -f build/disks/workshop-3.image ] || scripts/install-workshop.sh build/workshop-hd.img >/dev/null

run() {   # run NAME [lisarun options]: input spec on stdin
  local name=$1; shift
  python3 -I scripts/lisa-script.py > "build/$TAG-$name.input"
  build/lisarun --hd "$HD" --pram "$PRAM" --input "build/$TAG-$name.input" "$@" \
    > "build/$TAG-$name.log" 2>&1 || true
  grep -E '^(profile|powered|halted)' "build/$TAG-$name.log" | sed "s/^/$name: /"
}

# 2. the Workshop over the Office System, Don't Erase
cp build/office-hd.img "$HD"; rm -f "$PRAM"
{
  echo "raw 25000000 mouseto 600 208"     # Install
  echo "raw +500000 click"
  echo "raw +20000000 mouseto 600 121"    # OK: the disk on the internal connector
  echo "raw +500000 click"
  echo "raw +15000000 mouseto 590 69"     # Don't Erase
  echo "raw +500000 click"
  echo "wait 80000000"
  for d in 2 3 4 5 6 1; do
    case $d in
      1) f="$WS/688-0036_Pascal_Workshop_3.0_1.dc42" ;;
      2) f="$WS/688-0037_Pascal_Workshop_3.0_2.dc42" ;;
      *) f="build/disks/workshop-$d.image" ;;
    esac
    echo "insert $f"
    echo "raw +1 mouseto 600 118"         # Continue
    echo "raw +500000 click"
  done
  echo "wait 40000000"
  echo "raw +@ mouseto 607 117"           # OK: installed
  echo "raw +500000 click"
  echo "wait 20000000"
  echo "screen build/$TAG-workshop.pbm"
} | run workshop --disk "$WS/688-0036_Pascal_Workshop_3.0_1.dc42" --steps 1400000000

# 3 and 4. the ToolKit, then InstallTool, from the Workshop
{
  echo ws
  for n in 1 2 3 4 5; do
    echo "insert $(ls "$TK"/ToolKit_V3.0_${n}_*.dc42)"
    echo "wait 20000000"; echo "type R"; echo "wait 10000000"
    echo "type <-TK$n-*Install\\n"
    # every question has the default answer; disks 4 and 5 ask one
    # pair of questions per sample program
    if [ $n -ge 4 ]; then k=18; w=30000000; else k=5; w=40000000; fi
    for i in $(seq $k); do echo "wait $w"; echo ret; done
    echo "wait 150000000"
    echo "screen build/$TAG-tk$n.pbm"
    echo "type F"; echo "wait 10000000"; echo "type U"; echo "wait 5000000"
    echo "type TK$n\\n"; echo "wait 20000000"; echo "type  Q"; echo "wait 10000000"
  done
  echo "insert $WS/688-0043_Pascal_Workshop_3.0_8.dc42"
  echo "wait 40000000"
  echo "type F"; echo "wait 10000000"; echo "type C"; echo "wait 5000000"
  echo "type -LOWER-InstallTool.Obj\\n"; echo "wait 5000000"
  echo "type -#BOOT-InstallTool.Obj\\n"; echo "wait 40000000"
  echo "screen build/$TAG-installtool.pbm"
  echo "type U"; echo "wait 5000000"; echo "type LOWER\\n"; echo "wait 10000000"
  echo "type Q"; echo "wait 10000000"
  echo "type Q"; echo "wait 10000000"; echo "type Y"; echo "wait 60000000"
  echo "type P"; echo "wait 60000000"     # Power_off
} | run toolkit --disk '' --no-forcing --steps 7000000000

# Make sure that it ended properly and that the important files are there.
grep -q 'powered off by the OS' "build/$TAG-toolkit.log" ||
  { echo "the Workshop did not power off (build/$TAG-toolkit.log)"; exit 1; }
for f in TKLIB.OBJ TK2LIB.OBJ INTRINSIC.LIB TK/MAKE.TEXT InstallTool.Obj UBOXER.TEXT; do
  python3 -I scripts/lisafs.py ls "$HD" | grep -qi "^$(printf '%s' "$f" | sed 's/[.]/[.]/g') " ||
    { echo "missing on $HD: $f"; exit 1; }
done
echo "ToolKit development disk: $HD ($PRAM)"
