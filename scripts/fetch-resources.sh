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
#   images/disks/    TOSEC Lisa OS/Office System set + Lisa Software zip
#   docs/manuals/pdf/  original PDFs of the manuals excerpted in docs/manuals/

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:---all}"

IA="https://archive.org/download"
DTC="$IA/applelisadocsandmedia_dtc/APPLE%20SYSTEM%20INFO%20-%20LISA"

mkdir -p "$ROOT/images/roms" "$ROOT/images/disks" "$ROOT/docs/manuals/pdf"

fetch() { # fetch <url> <dest>
    local url="$1" dest="$2"
    if [ -s "$dest" ]; then echo "have  $(basename "$dest")"; return; fi
    echo "get   $(basename "$dest")"
    curl -fL --retry 3 -o "$dest" "$url"
}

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

fetch_os() {
    # Complete Lisa OS / Office System / Workshop disk set (32 disks)
    fetch "$IA/Apple_Lisa_TOSEC_2012_04_23/Apple_Lisa_TOSEC_2012_04_23.zip" \
          "$ROOT/images/disks/Apple_Lisa_TOSEC_2012_04_23.zip"
    # Alternate disk set
    fetch "$IA/lisa-software/Lisa%20Software.zip" "$ROOT/images/disks/Lisa_Software.zip"
    echo "Unzip with: (cd images/disks && unzip -o Apple_Lisa_TOSEC_2012_04_23.zip)"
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

case "$MODE" in
    --all)     fetch_roms; fetch_os; fetch_manuals ;;
    --roms)    fetch_roms ;;
    --os)      fetch_os ;;
    --manuals) fetch_manuals ;;
    *) echo "usage: $0 [--all|--roms|--os|--manuals]"; exit 2 ;;
esac
echo "done."
