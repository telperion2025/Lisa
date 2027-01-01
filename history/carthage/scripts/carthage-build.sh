#!/bin/bash
# carthage-build.sh - builds Carthage: the boot block, the kernel, the
# runtime library, the commands, and the root disk image
# build/carthage/carthage.img (a 5 MB ProFile image for lisarun --hd).
# Needs the cross compiler scripts/carthage-tools.sh builds and a host
# Free Pascal for the mkroot tool.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -eo pipefail
cd "$(dirname "$0")/.."
# The cross compiler, its library source, and the prefix of the m68k binutils.
TOOLS=build/carthage-tools
T=$TOOLS/fpc/lib/fpc/3.2.2
PC=$T/ppcross68k
S=$TOOLS/fpc-3.2.2/rtl
X=m68k-linux-gnu-
[ -f $TOOLS/binutils-prefix ] && X=$(cat $TOOLS/binutils-prefix)
[ -x $PC ] || { echo "carthage-build: run scripts/carthage-tools.sh first" >&2; exit 1; }
B=build/carthage
mkdir -p $B/boot $B/sys $B/rtl $B/cmd $B/cmd/o $B/tools
# The switches for all of Carthage: a plain 68000, optimised, and only
# assembled (-Cn), because the linking is done here.
PCFLAGS="-Tembedded -Cp68000 -O2 -XP$X -Cn -vew"
# the RTL's generic 32-bit multiply and divide give way to m68kmath.s
WEAK=""
for f in mul_dword mul_longint div_dword mod_dword div_longint mod_longint; do
  F=$(echo $f | tr a-z A-Z)
  WEAK="$WEAK -W fpc_$f -W FPC_$F"
done
# Filters the compiler's chatter, so that only warnings and errors are seen.
quiet() { grep -v "Note: \|^Free Pascal\|^Copyright\|^Target OS\|^Compiling\|^Assembling\|lines compiled\|^Closing\|^Linking" || true; }

# the boot block
${X}as -m68000 -o $B/boot/boot.o carthage/boot/boot.s
${X}ld -Ttext=0x20000 --oformat binary -o $B/boot/boot.bin $B/boot/boot.o

# the kernel
# Compile it, assemble its two assembler files, make the library's own
# arithmetic give way, and link it to one flat file.
$PC $PCFLAGS -Fu$T/units/m68k-embedded/rtl -Fipascal/src -Ficarthage/sys \
  -Fucarthage/sys -FU$B/sys -FE$B/sys carthage/sys/kernel.pas 2>&1 | quiet
${X}as -m68000 -o $B/sys/locore.o carthage/sys/locore.s
${X}as -m68000 -o $B/sys/m68kmath.o carthage/rtl/m68kmath.s
${X}objcopy $WEAK $T/units/m68k-embedded/rtl/system.o $B/sys/system.o
# The list of object files comes from the script that the compiler writes for
# the linker.
KOBJ=$(sed -n '/^INPUT (/,/^)/p' $B/sys/link*.res | grep '\.o$' | grep -v 'prt0.o\|/system.o')
rm -f $B/sys/link*.res $B/sys/ppas.sh
${X}ld -T carthage/sys/kernel.ld --gc-sections -e _start -Map $B/sys/kernel.map \
  -o $B/sys/kernel.elf $B/sys/locore.o $B/sys/m68kmath.o $KOBJ $B/sys/system.o
${X}objcopy -O binary $B/sys/kernel.elf $B/sys/kernel.bin

# the runtime library
# The system unit first, with the start-up code; then objpas and the
# libraries.
$PC $PCFLAGS -Us -Sg -Fi$S/inc -Fi$S/m68k -Ficarthage/rtl -Ficarthage/sys \
  -FE$B/rtl -FU$B/rtl carthage/rtl/system.pp 2>&1 | quiet
${X}objcopy $WEAK $B/rtl/system.o
${X}as -m68000 -o $B/rtl/crt0.o carthage/rtl/crt0.s
${X}as -m68000 -o $B/rtl/m68kmath.o carthage/rtl/m68kmath.s
$PC $PCFLAGS -Fu$B/rtl -Fi$S/inc -Fi$S/objpas -Fi$S/m68k -Ficarthage/rtl \
  -FU$B/rtl -FE$B/rtl $S/objpas/objpas.pp 2>&1 | quiet
for u in carthage/lib/*.pas; do
  [ -f "$u" ] || continue
  $PC $PCFLAGS -Fu$B/rtl -Fucarthage/lib -Ficarthage/sys -FU$B/rtl -FE$B/rtl "$u" 2>&1 | quiet
done

# the commands: carthage/cmd/NAME.pas becomes $B/cmd/NAME
for src in carthage/cmd/*.pas; do
  n=$(basename $src .pas)
  $PC $PCFLAGS -Fu$B/rtl -Fucarthage/lib -Ficarthage/sys -Ficarthage/lib \
    -FU$B/cmd/o -FE$B/cmd/o $src 2>&1 | quiet
  # The same as for the kernel: take the list of objects, and link with
  # Carthage's own script.
  OBJ=$(sed -n '/^INPUT (/,/^)/p' $B/cmd/o/link*.res | grep '\.o$' | grep -v prt0.o | awk '!seen[$0]++')
  rm -f $B/cmd/o/link*.res $B/cmd/o/ppas.sh
  ${X}ld -T carthage/rtl/user.ld --gc-sections -e _start -o $B/cmd/$n \
    $B/rtl/crt0.o $B/rtl/m68kmath.o $OBJ
done

# the root disk
# The program that writes the file system runs on this computer.
fpc -O2 -Ficarthage/sys -FU$B/tools -FE$B/tools carthage/tools/mkroot.pas 2>&1 | quiet
# carthage/proto names the directories and files; every command not in
# it goes in /bin (or /sbin for the system ones)
cp carthage/proto $B/proto
for f in $B/cmd/*; do
  [ -f "$f" ] || continue
  n=$(basename $f)
  grep -q "build/carthage/cmd/$n\$" carthage/proto && continue
  case $n in
    init|getty|fsck|reboot) d=/sbin ;;
    *) d=/bin ;;
  esac
  echo "f $d/$n 755 0 0 $f" >> $B/proto
done
# Two more names for the same command.
cat >> $B/proto <<EOP
h /sbin/halt /sbin/reboot
h /sbin/poweroff /sbin/reboot
EOP
# Put the boot block, the kernel and the files on the disk image.
$B/tools/mkroot $B/boot/boot.bin $B/sys/kernel.bin $B/proto $B/carthage.img
