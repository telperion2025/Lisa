#!/bin/bash
# make-mac-app.sh - builds the Mac app, build/Lisa.app, and its disk image,
# build/Lisa-VERSION.dmg (roadmap M10, docs/mac-app.md). Run on a Mac:
#
#   make app                       # or: scripts/make-mac-app.sh
#
# Needs Free Pascal (3.2.4, or 3.2.2) and Xcode's command line tools. With the FPC
# installer from freepascal.org (fpc-3.2.4.intelarm64-macosx.dmg), which has
# both compilers, lisarun is built for Apple silicon and Intel and joined
# into one universal binary; with only one compiler (Homebrew's fpc) it is
# built for this Mac alone. SDL2 comes inside the app: the universal
# SDL2.framework from libsdl.org's release is fetched once into build/mac.
# So does ROM S, the project's own boot ROM (docs/synthetic-roms.md), which
# the app runs on by default: from build/synth (make synth-rom, or
# SYNTH_DIR, a folder holding its .bin files, such as CI's build on Linux).
#
# Environment:
#   VERSION        the app's version (default: the latest v* tag, without
#                  the v, else 0.0.0)
#   ARCHS          "arm64 x86_64" (default: those this Free Pascal can build)
#   SYNTH_DIR      where ROM S's synth_*.bin files are (default build/synth)
#   WITH_ROMS=1    put images/roms/lisa's ROMs in the app too (for your
#                  own copy only: Apple's ROMs are not ours to hand out)
#   SIGN_ID        a "Developer ID Application: ..." identity to sign with
#                  (default: ad-hoc signing, which runs on this Mac only
#                  without a Gatekeeper warning)
#   NOTARY_PROFILE a notarytool keychain profile (xcrun notarytool
#                  store-credentials): notarize the DMG and staple it
#   BUNDLE_ID      default io.github.telperion2025.lisa
#   NO_DMG=1       stop after Lisa.app
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# What to build with, and where.
SDL2_VERSION=${SDL2_VERSION:-2.32.10}
BUNDLE_ID=${BUNDLE_ID:-io.github.telperion2025.lisa}
FPC=${FPC:-fpc}
FPCFLAGS=${FPCFLAGS:--O3 -Mobjfpc}
OUT=build/mac
APP=build/Lisa.app

if [ "$(uname)" != Darwin ]; then
  echo "make-mac-app.sh: this builds the Mac app, on a Mac" >&2
  exit 2
fi

# ROM S has to be there, or to be built.
SYNTH_DIR=${SYNTH_DIR:-build/synth}
if [ ! -f "$SYNTH_DIR/synth_boot_hi.bin" ]; then
  if [ -x build/carthage-tools/fpc/lib/fpc/3.2.2/ppcross68k ]; then
    make synth-rom
  else
    echo "make-mac-app.sh: no ROM S in $SYNTH_DIR: run make carthage-tools synth-rom first" >&2
    echo "  (or set SYNTH_DIR to a folder with synth_boot_hi.bin and the rest)" >&2
    exit 1
  fi
fi

# The version comes from the last tag, and the number of the build from the
# number of commits.
if [ -z "${VERSION:-}" ]; then
  VERSION=$(git describe --tags --match 'v[0-9]*' --abbrev=0 2>/dev/null || true)
  VERSION=${VERSION#v}
  VERSION=${VERSION:-0.0.0}
fi
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)

# Which architectures this Free Pascal can build (its driver picks
# ppca64 or ppcx64 by -P).
if [ -z "${ARCHS:-}" ]; then
  ARCHS=""
  $FPC -Paarch64 -iV >/dev/null 2>&1 && [ -n "$(command -v ppca64 || true)" ] && ARCHS="$ARCHS arm64"
  $FPC -Px86_64 -iV >/dev/null 2>&1 && [ -n "$(command -v ppcx64 || true)" ] && ARCHS="$ARCHS x86_64"
  if [ -z "$ARCHS" ]; then
    case $(uname -m) in arm64) ARCHS=arm64 ;; *) ARCHS=x86_64 ;; esac
  fi
fi
echo "Lisa.app $VERSION (build $BUILD, $COMMIT) for:$ARCHS"

# Xcode 15 and later link with a new linker that Free Pascal 3.2.2 does not
# know; the classic one is still there and links it as before.
LDCLASSIC=""
if ld -v 2>&1 | grep -q 'PROJECT:ld-[0-9]'; then
  LDCLASSIC="-k-ld_classic"
fi
LDCLASSIC=${FPC_LD_CLASSIC-$LDCLASSIC}

# Compile once for each processor.
bins=()
for a in $ARCHS; do
  case $a in
    arm64) cpu=aarch64; min=11.0 ;;
    x86_64) cpu=x86_64; min=10.13 ;;
    *) echo "unknown architecture $a" >&2; exit 2 ;;
  esac
  mkdir -p "$OUT/$a/units"
  echo "== lisarun for $a"
  # shellcheck disable=SC2086
  $FPC -P$cpu -Tdarwin $FPCFLAGS -WM$min $LDCLASSIC -FU"$OUT/$a/units" -FE"$OUT/$a" \
    -Fupascal/src -Futhird_party/python_to_pascal pascal/lisarun.pas >"$OUT/$a/build.log" 2>&1 || {
      tail -30 "$OUT/$a/build.log" >&2; exit 1; }
  grep -E 'lines compiled' "$OUT/$a/build.log" || true
  bins+=("$OUT/$a/lisarun")
done
# Join the programs into one that runs on both.
if [ ${#bins[@]} -gt 1 ]; then
  lipo -create "${bins[@]}" -output "$OUT/lisarun"
else
  cp "${bins[0]}" "$OUT/lisarun"
fi
lipo -info "$OUT/lisarun"

# SDL2, the universal framework from libsdl.org's release
fw="$OUT/SDL2-$SDL2_VERSION/SDL2.framework"
if [ ! -d "$fw" ]; then
  dmg="$OUT/SDL2-$SDL2_VERSION.dmg"
  [ -f "$dmg" ] || curl -fsSL -o "$dmg" \
    "https://github.com/libsdl-org/SDL/releases/download/release-$SDL2_VERSION/SDL2-$SDL2_VERSION.dmg"
  mnt=$(mktemp -d)
  hdiutil attach -nobrowse -readonly -mountpoint "$mnt" "$dmg" >/dev/null
  mkdir -p "$OUT/SDL2-$SDL2_VERSION"
  ditto "$mnt/SDL2.framework" "$fw"
  hdiutil detach "$mnt" >/dev/null
fi

echo "== $APP"
# Put the bundle together: program, library, description, icon and papers.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$OUT/lisarun" "$APP/Contents/MacOS/lisarun"
ditto "$fw" "$APP/Contents/Frameworks/SDL2.framework"
# only the library and its licence are needed, not the headers
rm -rf "$APP/Contents/Frameworks/SDL2.framework/Versions/A/Headers" "$APP/Contents/Frameworks/SDL2.framework/Headers"
min=11.0; case " $ARCHS " in *" x86_64 "*) min=10.13 ;; esac
sed -e "s/@VERSION@/$VERSION/" -e "s/@BUILD@/$BUILD/" -e "s/@BUNDLE_ID@/$BUNDLE_ID/" -e "s/@MIN_MACOS@/$min/" \
  packaging/macos/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp packaging/macos/Lisa.icns "$APP/Contents/Resources/Lisa.icns"
cp LICENSE NOTICE ACKNOWLEDGEMENTS.md "$APP/Contents/Resources/"
cp docs/mac-app.md "$APP/Contents/Resources/Lisa app guide.md"
echo "$COMMIT" > "$APP/Contents/Resources/commit"
# The project's own ROM goes in always.
mkdir -p "$APP/Contents/Resources/roms-synth"
cp "$SYNTH_DIR"/synth_boot_hi.bin "$SYNTH_DIR"/synth_boot_lo.bin \
   "$SYNTH_DIR"/synth_xl_boot_hi.bin "$SYNTH_DIR"/synth_xl_boot_lo.bin \
   "$SYNTH_DIR"/synth_card.bin "$APP/Contents/Resources/roms-synth/"
echo "ROM S: $(ls "$APP/Contents/Resources/roms-synth" | tr '\n' ' ')"
if [ "${WITH_ROMS:-}" = 1 ]; then
  mkdir -p "$APP/Contents/Resources/roms"
  cp images/roms/lisa/*.bin "$APP/Contents/Resources/roms/"
  echo "ROMs included (this copy is for you alone)"
fi
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# signing: the framework, then the app
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --timestamp --options runtime --sign "$SIGN_ID" "$APP/Contents/Frameworks/SDL2.framework"
  codesign --force --timestamp --options runtime --sign "$SIGN_ID" "$APP"
else
  codesign --force --sign - "$APP/Contents/Frameworks/SDL2.framework"
  codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "signed: ${SIGN_ID:-ad hoc}"

[ "${NO_DMG:-}" = 1 ] && exit 0

# The disk image: the app beside a link to the Applications folder.
echo "== DMG"
dmg="build/Lisa-$VERSION.dmg"
stage=$(mktemp -d)
ditto "$APP" "$stage/Lisa.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "Lisa $VERSION" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
rm -rf "$stage"
# Sign it, and have it checked by Apple, when the names for that are given.
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$dmg"
fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
ls -l "$dmg"
