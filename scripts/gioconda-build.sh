#!/bin/bash
# gioconda-build.sh - compile lisarun for Gioconda, the Pascal Unix
# (https://github.com/telperion2025/Gioconda), on another computer:
#
#   scripts/gioconda-build.sh GIOCONDA x86_64|aarch64 [program.pas]
#
# GIOCONDA is its source, built with its build.sh for that processor. The
# program goes to build/gioconda-<processor>/. On Gioconda itself nothing is
# needed but its own compiler (docs/gioconda.md):
#
#   fpc -O3 -Fupascal/src -Futhird_party/python_to_pascal -olisarun pascal/lisarun.pas
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -eo pipefail
cd "$(dirname "$0")/.."
# Gioconda's source, the processor, and the program to compile.
GIO=$(realpath "${1:?where is the source of Gioconda?}"); ARCH=${2:-x86_64}; PROG=${3:-pascal/lisarun.pas}
# The compiler for that processor.
case $ARCH in
  x86_64) PC=${GIOCONDA_FPC:-$HOME/.gioconda-fpc}/bin/ppcx64 ;;
  aarch64) PC=${GIOCONDA_FPC:-$HOME/.gioconda-fpc}/bin/ppcrossa64 ;;
  *) echo "gioconda-build.sh: x86_64 or aarch64?" >&2; exit 2 ;;
esac
# Its libraries, and a clean folder for the objects.
G=$GIO/build/$ARCH; O=build/gioconda-$ARCH; N=$(basename "$PROG" .pas)
rm -rf "$O/o-$N"; mkdir -p "$O/o-$N"
# Compile with Gioconda's library and not with that of this computer, and
# leave the linking to the next lines.
"$PC" -n -Tlinux -uLINUX -dGIOCONDA -dUNIX -dHASUNIX -Mobjfpc -O3 -Xd -XP "-FD$G/bin" -Cn -v0ew -vm6060 \
  "-Fu$G/rtl" "-Fu$G/units" "-Fu$G/fcl" -Fupascal/src -Futhird_party/python_to_pascal \
  "-FU$O/o-$N" "-FE$O/o-$N" "$PROG" | { grep -i ' error\|fatal' || true; }
# Take the list of objects from the linker script, without the start-up files
# of Linux.
OBJS=$(sed -n '/^INPUT *(/,/^)/p' "$O/o-$N"/link*.res | grep '\.o$' |
  grep -v 'prt0\|crti\|crtbegin\|crtend\|crtn' | awk '!seen[$0]++')
"$GIO/build/tools/ld" -o "$O/$N" "$G/rtl/crt0.o" $OBJS
ls -l "$O/$N"
