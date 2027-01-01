#!/usr/bin/env bash
# with-boot-rom.sh - run a regression script with every lisarun it starts
# on boot ROM REV (S, the replacement of docs/synthetic-roms.md, by
# default), the way the ROM census wraps lisarun (scripts/rom-census.sh).
# A run that names its own boot ROM (--boot-rom) keeps it. With S, --macxl
# becomes --model macxl (S's Mac XL build); REV synthetic is S with
# --rom-set synthetic: no Apple ROM file at all.
#
#   scripts/with-boot-rom.sh [REV] COMMAND...
#   e.g. scripts/with-boot-rom.sh S scripts/xenix.sh check
#        scripts/with-boot-rom.sh synthetic scripts/check-models.sh
#
# build/lisarun is the real lisarun again afterwards.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -uo pipefail
cd "$(dirname "$0")/.."
# Which ROM, and which command.
REV=S
case ${1:-} in S|H|F|D|C|B|3A|synthetic) REV=$1; shift ;; esac
[ $# -gt 0 ] || { echo "usage: $0 [REV] COMMAND..." >&2; exit 2; }
make -s build/lisarun || exit 1
# Put a small script in the place of lisarun, which adds the ROM to every
# call. It is taken away again at the end.
[ -f build/lisarun.real ] && { echo "with-boot-rom.sh: build/lisarun.real exists (another wrapper running?)" >&2; exit 2; }
cp build/lisarun build/lisarun.real
restore() { mv -f build/lisarun.real build/lisarun; }
trap restore EXIT
case $REV in
  synthetic) ADD="--rom-set synthetic"; MAPXL=1 ;;
  S) ADD="--boot-rom S"; MAPXL=1 ;;
  *) ADD="--boot-rom $REV"; MAPXL=0 ;;
esac
cat > build/lisarun <<WRAP
#!/usr/bin/env bash
args=()
for a in "\$@"; do
  case \$a in
    --boot-rom) exec "$PWD/build/lisarun.real" "\$@" ;;
    --macxl) if [ $MAPXL = 1 ]; then args+=(--model macxl); else exec "$PWD/build/lisarun.real" "\$@"; fi ;;
    *) args+=("\$a") ;;
  esac
done
exec "$PWD/build/lisarun.real" $ADD "\${args[@]}"
WRAP
chmod +x build/lisarun
touch build/lisarun        # newer than the sources: the scripts' make leaves it
"$@"
