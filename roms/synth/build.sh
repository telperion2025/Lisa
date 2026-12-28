#!/bin/bash
# build.sh - builds the replacement boot ROM (docs/synthetic-roms.md
# stage 2 on) into build/synth: synth_boot_hi.bin and synth_boot_lo.bin for
# the Lisa models, synth_xl_boot_hi.bin and synth_xl_boot_lo.bin for the
# Macintosh XL, each with its whole image and its similarity map.
# Needs the m68k cross tools of scripts/carthage-tools.sh (make
# carthage-tools).
#
#   roms/synth/build.sh        (make synth-rom runs it)
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -eo pipefail
cd "$(dirname "$0")/../.."
TOOLS=build/carthage-tools
T=$TOOLS/fpc/lib/fpc/3.2.2
PC=$T/ppcross68k
# The cross tools' prefix, unless the tools' build wrote another down.
X=m68k-linux-gnu-
[ -f $TOOLS/binutils-prefix ] && X=$(cat $TOOLS/binutils-prefix)
[ -x $PC ] || { echo "roms/synth: run make carthage-tools first" >&2; exit 1; }
S=${SYNTH_SRC:-roms/synth}
B=${SYNTH_OUT:-build/synth}   # SYNTH_OUT: another output directory
mkdir -p $B
# The font is made from the emulator's own copy.
python3 -I $S/gen-font.py pascal/src/font8x8.inc $B/font.s
build() {   # build VARIANT XL VERSION PREFIX
  local v=$1 xl=$2 version=$3 prefix=$4 o=$B/$1
  mkdir -p $o
  # The assembly parts, with XL telling them which screen.
  for f in rom disk test; do
    ${X}as -m68000 -I $S --defsym XL=$xl -o $o/$f.o $S/$f.s
  done
  ${X}as -m68000 -o $o/font.o $B/font.s
  local def=""; [ $xl = 1 ] && def=-dXL
  # boot.pas, with no system unit's start-up code.
  $PC $def -Tembedded -Cp68000 -O2 -XP$X -Cn -vew -Fu$T/units/m68k-embedded/rtl \
    -FU$o -FE$o $S/boot.pas >$o/fpc.log 2>&1 || { cat $o/fpc.log; exit 1; }
  # Link by rom.ld, then make the plain binary and the list of symbols.
  ${X}ld -T $S/rom.ld --gc-sections -e romstart -Map $o/rom.map -o $o/rom.elf \
    $o/rom.o $o/disk.o $o/test.o $o/font.o $o/boot.o
  ${X}objcopy -O binary $o/rom.elf $o/rom.bin
  ${X}nm $o/rom.elf > $o/rom.nm
  python3 -I $S/finish.py $o/rom.bin $o/rom.nm $version $B $prefix
}
build lisa 0 0x0280 synth_boot
build xl 1 0x0380 synth_xl_boot
# the Dual Parallel Port card's ID ROM: 2 KB, unused bytes $FF
mkdir -p $B/card
${X}as -m68000 -o $B/card/card.o $S/card.s
${X}objcopy -O binary -j .text $B/card/card.o $B/card/card.bin
python3 -I -c 'import sys; b=open(sys.argv[1],"rb").read(); open(sys.argv[2],"wb").write(b+b"\xff"*(2048-len(b)))' \
  $B/card/card.bin $B/synth_card.bin
