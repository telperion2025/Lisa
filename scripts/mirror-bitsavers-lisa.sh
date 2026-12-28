#!/usr/bin/env bash
# mirror-bitsavers-lisa.sh — pull the bitsavers Apple Lisa subtrees:
#
#   pdf/   <- pdf/apple/lisa     documents: manuals, schematics, OCR text, listings
#   bits/  <- bits/Apple/Lisa    binaries: ROM dumps, firmware, disk images
#
# bitsavers.org returns 403 to bulk wget crawls; rsync is the archive's
# preferred clone/sync method. This script rsyncs ONLY the Lisa subtrees
# (not the whole ~TB archive) and falls back through the official mirrors.
#
# Usage: ./scripts/mirror-bitsavers-lisa.sh [dest-dir] [--pdf|--bits|--all]
#   default dest: ./bitsavers-lisa/   default mode: --all
#
# Re-run any time: rsync copies only what changed.
# Whole-archive clone (NOT recommended here — it's huge) would be:
#   rsync -av --delete rsync://bitsavers.org/bitsavers/ bitsavers/

set -euo pipefail

# Where to put the files, and what to get.
DEST="${1:-bitsavers-lisa}"
MODE="${2:---all}"

# Official rsync mirrors (in fallback order). Each entry is a rsync URL
# prefix whose root corresponds to the bitsavers.org web root.
MIRRORS=(
    "rsync://bitsavers.org/bitsavers"
    "rsync://ftpmirror.your.org/everything/pub/misc/bitsavers"
    "rsync://ftpmirror.infania.net/bitsavers"
    "rsync://eldanna.ocaml.nl/bitsavers"
)

# Web mirrors for the (discouraged) wget fallback:
#   http://bitsavers.informatik.uni-stuttgart.de/
#   http://bitsavers.trailing-edge.com/
#   http://www.mirrorservice.org/sites/www.bitsavers.org/
#   http://ftpmirror.your.org/pub/misc/bitsavers/
#   http://www.bighole.nl/pub/mirror/www.bitsavers.org/
#   https://archive.decromancer.ca/bitsavers.org/

mkdir -p "$DEST"
cd "$DEST"

# Tries the mirrors one after the other until one works.
rsync_tree() { # rsync_tree <rel-remote-path> <local-dir>
    local rel="$1" localdir="$2" m
    mkdir -p "$localdir"
    for m in "${MIRRORS[@]}"; do
        echo "rsync  $m/$rel/ -> $localdir/"
        if rsync -av --timeout=60 "$m/$rel/" "$localdir/"; then
            echo "ok     $localdir/ via $m"
            return 0
        fi
        echo "warn:  $m failed, trying next mirror"
    done
    echo "error: all rsync mirrors failed for $rel" >&2
    return 1
}

# The papers.
do_pdf() {
    rsync_tree "pdf/apple/lisa" "pdf"
    cat <<'EOF'

pdf/ tree — key spots for the emulator:
  hardware/COP421/lisacop.txt           COP421 COPS disassembly (keyboard/mouse)
  hardware/Lisa_1_IO_Board/              Lisa 1 I/O board schematics
  hardware/Lisa_2_10_IO_Board/           Lisa 2/10 I/O board schematics
  firmware/                              boot ROM docs + IO_ROM_88_Listing_Dec83.pdf
  service/                               service docs incl. Parallel Interface Card
  development_history/memos/             first-party Kato memo
EOF
}

# The binaries.
do_bits() {
    rsync_tree "bits/Apple/Lisa" "bits"
    cat <<'EOF'

bits/ tree — key spots for the emulator:
  firmware/                             341-xxxx ROM dumps (boot ROM B/C/D, I/O ROMs,
                                        28L22 PROM, COP421 dump) — compare MD5s against
                                        images/roms/lisa_rom_collection/
  firmware/REV_H_BOOT_SOURCE_*.IMAGE    boot ROM source disk images
  (watch for boot/TOSEC/Twiggy media — would narrow the M5 gap)
EOF
}

# Do what was asked for.
case "$MODE" in
    --all)  do_pdf; do_bits ;;
    --pdf)  do_pdf ;;
    --bits) do_bits ;;
    *) echo "usage: $0 [dest-dir] [--all|--pdf|--bits]"; exit 2 ;;
esac

echo
echo "Mirrored into: $PWD (pdf/ + bits/)"
echo "Add to .gitignore if mirrored inside a clone; repo policy commits only"
echo "curated extracts (docs/, images/roms/, images/disks/)."
