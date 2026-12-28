#!/usr/bin/env bash
# m68k-tools.sh - build the Free Pascal cross compiler that ROM S (roms/synth)
# is built with: ppcross68k for the m68k-embedded target, its 68000 RTL, and
# check the m68k binutils it links with (roadmap step 922).
#
#   scripts/m68k-tools.sh          (make m68k-tools runs it)
#
# Needs a host Free Pascal 3.2 (the one that builds lisarun) and GNU
# binutils for m68k: on Debian or Ubuntu `apt install binutils-m68k-linux-gnu`
# (prefix m68k-linux-gnu-), elsewhere binutils configured with
# --target=m68k-elf (prefix m68k-elf-). M68K_BINUTILS overrides the
# prefix. The Free Pascal 3.2.2 source is fetched from SourceForge once,
# checked against its SHA-256, and kept in build/m68k-tools/; a copy
# already on disk can be given as M68K_FPC_SRC (the unpacked
# fpc-3.2.2 directory). Everything it builds stays in build/m68k-tools/.
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
# Stop at the first error, also inside a pipe, and when a variable is not set.
set -euo pipefail
cd "$(dirname "$0")/.."
TOOLS=$PWD/build/m68k-tools
FPC_VERSION=3.2.2
FPC_TGZ=fpc-$FPC_VERSION.source.tar.gz
FPC_URL=https://downloads.sourceforge.net/project/freepascal/Source/$FPC_VERSION/$FPC_TGZ
FPC_SHA256=d542e349de246843d4f164829953d1f5b864126c5b62fd17c9b45b33e23d2f44
# Until 2026-12-28 the folder had another name. Tools built then still serve.
if [ ! -e "$TOOLS" ] && [ -d build/carthage-tools ]; then mv build/carthage-tools "$TOOLS"; fi
mkdir -p "$TOOLS"

# Find the binutils, and remember their prefix for the other scripts.
prefix=${M68K_BINUTILS:-}
if [ -z "$prefix" ]; then
  for p in m68k-linux-gnu- m68k-elf- m68k-unknown-elf-; do
    if command -v "${p}as" >/dev/null && command -v "${p}ld" >/dev/null; then prefix=$p; break; fi
  done
fi
if [ -z "$prefix" ]; then
  echo "m68k-tools: no m68k binutils (apt install binutils-m68k-linux-gnu, or binutils --target=m68k-elf)" >&2
  exit 1
fi
echo "$prefix" > "$TOOLS/binutils-prefix"

# Nothing to do when the compiler is there already.
PPC=$TOOLS/fpc/lib/fpc/$FPC_VERSION/ppcross68k
if [ -x "$PPC" ] && [ -f "$TOOLS/fpc/lib/fpc/$FPC_VERSION/units/m68k-embedded/rtl/system.ppu" ]; then
  echo "m68k-tools: $PPC is built (binutils ${prefix})"
  exit 0
fi

# Get the source, once, and make sure that it is the right one.
SRC=${M68K_FPC_SRC:-}
if [ -z "$SRC" ]; then
  SRC=$TOOLS/fpc-$FPC_VERSION
  if [ ! -d "$SRC" ]; then
    if [ ! -f "$TOOLS/$FPC_TGZ" ]; then
      echo "m68k-tools: fetching $FPC_URL"
      curl -fL --retry 3 -o "$TOOLS/$FPC_TGZ.part" "$FPC_URL"
      mv "$TOOLS/$FPC_TGZ.part" "$TOOLS/$FPC_TGZ"
    fi
    sum=$( (sha256sum "$TOOLS/$FPC_TGZ" 2>/dev/null || shasum -a 256 "$TOOLS/$FPC_TGZ") | cut -d' ' -f1)
    if [ "$sum" != "$FPC_SHA256" ]; then
      echo "m68k-tools: $FPC_TGZ has SHA-256 $sum, expected $FPC_SHA256" >&2
      exit 1
    fi
    # Unpack it.
    tar xzf "$TOOLS/$FPC_TGZ" -C "$TOOLS"
  fi
fi

echo "m68k-tools: building ppcross68k and the m68k-embedded RTL (a few minutes)"
# macOS keeps its libraries in the SDK, and FPC's makefiles do not read the
# fpc.cfg that says where.
opt=()
[ "$(uname)" = Darwin ] && opt=(OPT="-Fl$(xcrun --show-sdk-path)/usr/lib")
make -C "$SRC" -j"${JOBS:-4}" ${opt[@]+"${opt[@]}"} crossall OS_TARGET=embedded CPU_TARGET=m68k \
  CROSSOPT="-Cp68000 -O2" BINUTILSPREFIX="$prefix" FPC="${FPC:-fpc}" >"$TOOLS/build.log" 2>&1 \
  || { tail -20 "$TOOLS/build.log"; exit 1; }
# Install what was built into its own folder.
make -C "$SRC" ${opt[@]+"${opt[@]}"} crossinstall OS_TARGET=embedded CPU_TARGET=m68k \
  CROSSOPT="-Cp68000 -O2" BINUTILSPREFIX="$prefix" INSTALL_PREFIX="$TOOLS/fpc" >>"$TOOLS/build.log" 2>&1 \
  || { tail -20 "$TOOLS/build.log"; exit 1; }
echo "m68k-tools: $PPC (binutils ${prefix})"
