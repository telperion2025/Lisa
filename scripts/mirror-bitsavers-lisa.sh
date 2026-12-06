#!/usr/bin/env bash
# mirror-bitsavers-lisa.sh — mirror the bitsavers Apple Lisa trees into
# ./bitsavers-lisa/ for local reference:
#
#   pdf/   <- http://bitsavers.org/pdf/apple/lisa/     documents: manuals,
#           schematics, OCR text, listings (PDFs, .txt, zips)
#   bits/  <- http://bitsavers.org/bits/Apple/Lisa/     binaries: ROM dumps,
#           firmware zips, disk images (.BIN, .IMAGE, .zip, ...)
#
# Run from your dev machine (bitsavers blocks automated downloads from
# sandboxes, but allows normal client downloads).
#
# Usage: ./scripts/mirror-bitsavers-lisa.sh [dest-dir] [--pdf|--bits|--all]
#   default dest: ./bitsavers-lisa/   default mode: --all
#
# Re-running resumes: wget -c continues partial files and skips complete ones.
#
# Mirror fallbacks if bitsavers.org is slow/unreachable (same trees):
#   http://bitsavers.trailing-edge.com/{pdf,bits}/... (path case differs:
#   pdf/apple/lisa, bits/Apple/Lisa)
#   http://bitsavers.informatik.uni-stuttgart.de/{pdf,bits}/...
#   http://bitsavers.computerhistory.org/{pdf,bits}/...

set -euo pipefail

DEST="${1:-bitsavers-lisa}"
MODE="${2:---all}"
BASE_PDF="http://bitsavers.org/pdf/apple/lisa"
BASE_BITS="http://bitsavers.org/bits/Apple/Lisa"

mkdir -p "$DEST"
cd "$DEST"

# -m      mirror (infinite depth, timestamps)
# -np     no parent — stay under the Lisa subtree
# -nH     no host dir; --cut-dirs strips the fixed path prefix
# -c      continue/resume partial downloads
# --wait  politeness pause between requests
WGET_OPTS=(-m -np -nH -c --wait=2 --random-wait --tries=3 --timeout=60 -R .html)

mirror_pdf() {
    mkdir -p pdf && cd pdf
    wget "${WGET_OPTS[@]}" --cut-dirs=4 \
         -A .pdf,.txt,.zip,.dvi,.ps,.tgz,.tar \
         "$BASE_PDF/"
    cd ..
    cat <<'EOF'

pdf/ tree — key spots for the emulator:
  hardware/COP421/lisacop.txt           COP421 COPS disassembly (keyboard/mouse)
  hardware/Lisa_1_IO_Board/             Lisa 1 I/O board schematics
  hardware/Lisa_2_10_IO_Board/          Lisa 2/10 I/O board schematics
  firmware/                             boot ROM docs + IO_ROM_88_Listing_Dec83.pdf
  service/                              service docs incl. Parallel Interface Card
  development_history/memos/            first-party Kato memo
EOF
}

mirror_bits() {
    mkdir -p bits && cd bits
    wget "${WGET_OPTS[@]}" --cut-dirs=3 \
         -A .bin,.BIN,.image,.IMAGE,.zip,.ZIP,.rom,.ROM,.txt,.TXT,.md,.a,.adu \
         "$BASE_BITS/"
    cd ..
    cat <<'EOF'

bits/ tree — key spots for the emulator:
  firmware/                            341-xxxx ROM dumps (boot ROM B/C/D, I/O ROMs,
                                       28L22 PROM, COP421 dump) — compare MD5s against
                                       images/roms/lisa_rom_collection/
  firmware/REV_H_BOOT_SOURCE_*.IMAGE   boot ROM source disk images
  (disk images if present: boot/TOSEC media for M3/M4/M5)
EOF
}

case "$MODE" in
    --all)  mirror_pdf; mirror_bits ;;
    --pdf)  mirror_pdf ;;
    --bits) mirror_bits ;;
    *) echo "usage: $0 [dest-dir] [--all|--pdf|--bits]"; exit 2 ;;
esac

echo
echo "Mirrored into: $PWD (pdf/ + bits/)"
