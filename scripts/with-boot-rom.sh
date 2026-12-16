#!/usr/bin/env bash
# with-boot-rom.sh - run a regression script with every lisarun it starts
# on boot ROM REV (S, the replacement of docs/synthetic-roms.md, by
# default), the way the ROM census wraps lisarun (scripts/rom-census.sh).
# A run that names its own boot ROM (--boot-rom, --macxl) keeps it.
#
#   scripts/with-boot-rom.sh [REV] COMMAND...
#   e.g. scripts/with-boot-rom.sh S make carthage-check
#
# build/lisarun is the real lisarun again afterwards.
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -uo pipefail
cd "$(dirname "$0")/.."
REV=S
case ${1:-} in S|H|F|D|C|B|3A) REV=$1; shift ;; esac
[ $# -gt 0 ] || { echo "usage: $0 [REV] COMMAND..." >&2; exit 2; }
make -s build/lisarun || exit 1
[ -f build/lisarun.real ] && { echo "with-boot-rom.sh: build/lisarun.real exists (another wrapper running?)" >&2; exit 2; }
cp build/lisarun build/lisarun.real
restore() { mv -f build/lisarun.real build/lisarun; }
trap restore EXIT
cat > build/lisarun <<WRAP
#!/usr/bin/env bash
for a in "\$@"; do
  case \$a in --boot-rom|--macxl) exec "$PWD/build/lisarun.real" "\$@" ;; esac
done
exec "$PWD/build/lisarun.real" --boot-rom $REV "\$@"
WRAP
chmod +x build/lisarun
touch build/lisarun        # newer than the sources: the scripts' make leaves it
"$@"
