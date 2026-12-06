#!/usr/bin/env bash
# mirror-bitsavers-lisa.sh — mirror the bitsavers Apple Lisa document tree
# (PDFs, OCR text, firmware zips) into bitsavers-lisa/ for local reference.
#
# Run from your dev machine (bitsavers blocks automated downloads from
# sandboxes, but allows normal client downloads).
#
# Usage: ./scripts/mirror-bitsavers-lisa.sh [dest-dir]
#   default dest: ./bitsavers-lisa/
#
# Re-running resumes: wget -c continues partial files and skips complete ones.

set -euo pipefail

DEST="${1:-bitsavers-lisa}"
BASE="http://bitsavers.org/pdf/apple/lisa"
# Mirror fallback if bitsavers.org is slow/unreachable:
#   http://bitsavers.trailing-edge.com/pdf/apple/lisa
#   http://bitsavers.computerhistory.org/pdf/apple/lisa

mkdir -p "$DEST"
cd "$DEST"

# -m      mirror (infinite depth, timestamps)
# -np     no parent — stay under /pdf/apple/lisa
# -nH     no host dir; --cut-dirs=4 drops pdf/apple/lisa prefix remnants
# -c      continue/resume partial downloads
# --wait  politeness pause between requests
wget -m -np -nH --cut-dirs=4 -c \
     --wait=2 --random-wait --tries=3 --timeout=60 \
     -A .pdf,.txt,.zip,.dvi,.ps,.tgz,.tar \
     -R .html \
     "$BASE/"

echo
echo "Mirrored into: $PWD"
echo "Useful spots:"
echo "  hardware/COP421/lisacop.txt          COP421 COPS disassembly (keyboard/mouse)"
echo "  hardware/Lisa_1_IO_Board/            Lisa 1 I/O board schematics"
echo "  hardware/Lisa_2_10_IO_Board/         Lisa 2/10 I/O board schematics"
echo "  hardware/COP421/                     COP421 binary dump zip"
echo "  firmware/                            boot ROMs, I/O ROM listings (incl. IO_ROM_88_Listing_Dec83.pdf)"
echo "  service/                             service docs incl. Parallel Interface Card"
