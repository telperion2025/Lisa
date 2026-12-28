#!/usr/bin/env bash
# fetch-resources.sh — download Lisa ROMs, OS disk images and manuals
# for development, per docs/research/resource-catalog.md.
#
# Storage policy (repo README): material is presumed abandonware and kept
# purely for development (boot/regression/acceptance testing); removed
# promptly on rights-holder request. The CHM Lisa OS 3.1 source is NOT
# downloaded here — its Apple Academic License forbids redistribution; it
# must be obtained and read privately from the Computer History Museum.
#
# Usage: ./scripts/fetch-resources.sh [--all | --roms | --os | --manuals]
# Default target: --all. Layout:
#   images/roms/     boot ROM dumps and I/O ROM (from the DTC collection)
#   images/disks/    TOSEC Lisa OS/Office System set + Lisa Software zip,
#                    MacWorks XL 3.0 disks (images/disks/macworks_xl/),
#                    MacWorks Plus 1.0 disks (images/disks/macworks_plus/)
#   docs/manuals/pdf/  original PDFs of the manuals excerpted in docs/manuals/

set -euo pipefail
# Where to put things, and what to get.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:---all}"

# The places on the Internet Archive.
IA="https://archive.org/download"
DTC="$IA/applelisadocsandmedia_dtc/APPLE%20SYSTEM%20INFO%20-%20LISA"

mkdir -p "$ROOT/images/roms" "$ROOT/images/disks" "$ROOT/docs/manuals/pdf"

# Loads one file, unless it is there already.
fetch() { # fetch <url> <dest>
    local url="$1" dest="$2"
    if [ -s "$dest" ]; then echo "have  $(basename "$dest")"; return; fi
    echo "get   $(basename "$dest")"
    curl -fL --retry 3 -o "$dest" "$url"
}

# The boot ROM's source and papers.
fetch_roms() {
    # Boot ROM assembly source + info (text and PDF, DTC collection).
    # Verified 2026-12-06: actual IA path includes "Lisa Boot ROM Source/".
    local ROMSRC="$DTC/LCP%20Lisa%20Boot%20ROM/Lisa%20Boot%20ROM%20Source"
    fetch "$ROMSRC/Lisa%20Boot%20ROM%20RM248.B.TEXT" "$ROOT/images/roms/RM248.B.TEXT"
    fetch "$ROMSRC/Lisa%20Boot%20ROM%20RM248.E.TEXT" "$ROOT/images/roms/RM248.E.TEXT"
    fetch "$ROMSRC/Lisa%20Boot%20ROM%20RM248.G.TEXT" "$ROOT/images/roms/RM248.G.TEXT"
    fetch "$ROMSRC/Lisa%20Boot%20ROM%20RM248.K.TEXT" "$ROOT/images/roms/RM248.K.TEXT"
    fetch "$ROMSRC/Lisa%20Boot%20ROM%20RM248.M.TEXT" "$ROOT/images/roms/RM248.M.TEXT"
    fetch "$ROMSRC/Lisa%20Boot%20ROM%20RM248.S.TEXT" "$ROOT/images/roms/RM248.S.TEXT"
    fetch "$ROMSRC/LisaBootROMInfo.pdf"            "$ROOT/images/roms/LisaBootROMInfo.pdf"
    fetch "$ROMSRC/LisaBootROMInfo_djvu.txt"       "$ROOT/images/roms/LisaBootROMInfo_djvu.txt"
    # AsmListIntro.pdf name/path varies on IA; intro text already in docs/manuals/.
    fetch "$ROMSRC/LisaBootROMAsmListIntro.pdf"    "$ROOT/images/roms/LisaBootROMAsmListIntro.pdf" || echo "warn: LisaBootROMAsmListIntro.pdf not found (non-fatal)"
    fetch "$ROMSRC/LisaBootROMListing.pdf"         "$ROOT/images/roms/LisaBootROMListing.pdf"
    fetch "$ROMSRC/LisaBootROMListing_djvu.txt"    "$ROOT/images/roms/LisaBootROMListing_djvu.txt"
    echo "NOTE: binary boot ROM / I/O ROM dumps for emulation are distributed"
    echo "      via the LisaEm Original ROM Package (Macintosh Repository)"
    echo "      https://www.macintoshrepository.org/74470-lisaem-original-rom-package"
    echo "      Download those by hand into images/roms/ (repo upload of binaries"
    echo "      is done separately per house policy)."
}

# The disks of the Lisa's own systems and of MacWorks.
fetch_os() {
    # Complete Lisa OS / Office System / Workshop disk set (32 disks)
    fetch "$IA/Apple_Lisa_TOSEC_2012_04_23/Apple_Lisa_TOSEC_2012_04_23.zip" \
          "$ROOT/images/disks/Apple_Lisa_TOSEC_2012_04_23.zip"
    # Alternate disk set
    fetch "$IA/lisa-software/Lisa%20Software.zip" "$ROOT/images/disks/Lisa_Software.zip"
    echo "Unzip with: (cd images/disks && unzip -o Apple_Lisa_TOSEC_2012_04_23.zip)"
    # MacWorks XL 3.0 (Mac software on the Lisa / Macintosh XL), for
    # scripts/macworks.sh. bitsavers refuses some clients; the
    # mirror-bitsavers-lisa.sh rsync gets the same files.
    mkdir -p "$ROOT/images/disks/macworks_xl"
    local MW="http://bitsavers.org/bits/Apple/Lisa/macworks_xl"
    fetch "$MW/MacWorksXL_3.0_May1985.dc42" "$ROOT/images/disks/macworks_xl/MacWorksXL_3.0_May1985.dc42" ||
        echo "warn: MacWorks XL boot disk not fetched (non-fatal)"
    fetch "$MW/MacWorksXL_Sys_Disk.dc42" "$ROOT/images/disks/macworks_xl/MacWorksXL_Sys_Disk.dc42" ||
        echo "warn: MacWorks XL System Disk not fetched (non-fatal)"
    # MacWorks Plus 1.0 (the 800K installer needs lisarun --double-sided),
    # for scripts/macworks-plus.sh.
    mkdir -p "$ROOT/images/disks/macworks_plus"
    local MWP="http://bitsavers.org/bits/Apple/Lisa/macworksPlus"
    local f
    for f in macworksplus_boot_1988_400k.dc42 macworksplus_install.dc42; do
        fetch "$MWP/$f" "$ROOT/images/disks/macworks_plus/$f" ||
            echo "warn: MacWorks Plus $f not fetched (non-fatal)"
    done
}

fetch_manuals() {
    # Hardware documentation PDFs (bitsavers originals via mirrors)
    fetch "$IA/bitsavers_applelisahReferenceManualJul81_5868842/Lisa_Hardware_Reference_Manual_Jul81.pdf" \
          "$ROOT/docs/manuals/pdf/Lisa_Hardware_Reference_Manual_Jul81.pdf"
    fetch "$DTC/LCP%20Lisa%20Hardware/LisaHardwareInfoCS460.pdf" \
          "$ROOT/docs/manuals/pdf/LisaHardwareInfoCS460.pdf"
    fetch "$DTC/LCP%20Lisa%20Hardware/Lisa1to2Upgrade.pdf" \
          "$ROOT/docs/manuals/pdf/Lisa1to2Upgrade.pdf"
    # If bitsavers mirrors are reachable from your network, the fuller set:
    #   http://bitsavers.org/pdf/apple/lisa/   (canonical tree)
    #   https://archive.decromancer.ca/bitsavers.org/pdf/apple/lisa/  (mirror)
}


fetch_io() {
    # COPS / I/O-board material (fleet-coder request, docs/research/cops-input.md)
    # bitsavers canonical tree (blocked for bots; fine from a dev machine):
    local BS="http://bitsavers.org/pdf/apple/lisa/hardware"
    mkdir -p "$ROOT/docs/manuals/pdf/io_board" "$ROOT/docs/research/cops"
    # COP421 program disassembly with comments — the COPS ground truth
    fetch "$BS/COP421/lisacop.txt" "$ROOT/docs/research/cops/lisacop.txt"
    # I/O board schematics (Lisa 1 + Lisa 2/10) and sibling motherboard dirs
    fetch "$BS/Lisa_1_IO_Board/050-4008-K_Lisa_IO.pdf" "$ROOT/docs/manuals/pdf/io_board/050-4008-K_Lisa_IO.pdf"
    fetch "$BS/Lisa_1_IO_Board/620-0117-P-1of1.pdf"    "$ROOT/docs/manuals/pdf/io_board/620-0117-P-1of1.pdf"
    fetch "$BS/Lisa_2_10_IO_Board/050-4019-A_Lisa_IO_2-10.pdf" "$ROOT/docs/manuals/pdf/io_board/050-4019-A_Lisa_IO_2-10.pdf" || echo "warn: 2/10 IO schematic name may differ; list $BS/Lisa_2_10_IO_Board/" 
    # Updated hardware manual + first-party Kato memo + parallel (Profile) card
    fetch "$BS/../Lisa_Hardware_Manual_Sep82.pdf" "$ROOT/docs/manuals/pdf/Lisa_Hardware_Manual_Sep82.pdf"
    fetch "$BS/../../../development_history/memos/Kato_-_Lisa_Hardware_19851012.pdf" "$ROOT/docs/manuals/pdf/Kato_-_Lisa_Hardware_19851012.pdf" || true
    fetch "http://bitsavers.trailing-edge.com/pdf/apple/lisa/service/029-0176-A_Lisa_Parallel_Interface_Card.pdf" "$ROOT/docs/manuals/pdf/io_board/029-0176-A_Lisa_Parallel_Interface_Card.pdf"
    # Full OCR text of the Jul81 reference manual (COPS protocol pp.26-36)
    fetch "$IA/bitsavers_applelisahReferenceManualJul81_5868842/Lisa_Hardware_Reference_Manual_Jul81_djvu.txt" \
          "$ROOT/docs/manuals/pdf/Lisa_Hardware_Reference_Manual_Jul81_djvu.txt"
    echo "IO_ROM_88: also grab IO_ROM_88_Listing_Dec83.pdf from $BS/../firmware/"
}

# Do what was asked for.
case "$MODE" in
    --all)     fetch_roms; fetch_os; fetch_manuals; fetch_io ;;
    --roms)    fetch_roms ;;
    --os)      fetch_os ;;
    --manuals) fetch_manuals ;;
    --io)      fetch_io ;;
    *) echo "usage: $0 [--all|--roms|--os|--manuals|--io]"; exit 2 ;;
esac
echo "done."
