#!/usr/bin/env bash
# rom-census.sh - run regression scripts with every lisarun writing a ROM
# trace (lisarun --rom-trace), then summarise them (stage 0 of
# docs/synthetic-roms.md; the result is docs/synthetic-roms-census).
#
#   scripts/rom-census.sh [SCRIPT ...]     (default: the census of 2026-12-15,
#                                          without Carthage, since removed)
#
# Each SCRIPT is a command line, quoted, such as 'scripts/xenix.sh check'.
# The traces go to build/romtrace (NNN-TAG.log, .args, .snapN), each
# script's output to build/romtrace-TAG.out, the summary to
# build/romtrace/report.txt. build/lisarun is the real lisarun again
# afterwards. The disk images the scripts need must be where they look
# for them (docs/running.md); scripts that install first are listed
# before the ones that use the install.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -uo pipefail
cd "$(dirname "$0")/.."
SCRIPTS=("$@")
[ ${#SCRIPTS[@]} -eq 0 ] && SCRIPTS=(
  'scripts/check-models.sh' 'scripts/install-workshop.sh'
  'scripts/check-environments.sh' 'scripts/check-lisa1-roms.sh'
  'scripts/macworks.sh install' 'scripts/macworks.sh check' 'scripts/macworks-plus.sh install'
  'scripts/xenix.sh install' 'scripts/xenix.sh check'
  'env WIDGET=1 scripts/xenix.sh install' 'env WIDGET=1 scripts/xenix.sh check'
  'scripts/install-office.sh' 'scripts/install-office-apps.sh' 'scripts/check-office-daily.sh'
  'scripts/check-workshop-disks.sh')
# Put a small script in the place of lisarun, which calls the real one with
# the trace switched on. It is taken away again at the end, whatever happens.
make -s build/lisarun || exit 1
OUT=build/romtrace
mkdir -p "$OUT"
cp build/lisarun build/lisarun.real
restore() { mv -f build/lisarun.real build/lisarun; }
trap restore EXIT
cat > build/lisarun <<WRAP
#!/usr/bin/env bash
d="$PWD/$OUT"
n=\$(( \$(ls "\$d"/*.log 2>/dev/null | wc -l) + 1 ))
f="\$d/\$(printf %03d \$n)-\${CENSUS_TAG:-run}.log"
printf '%q ' "\$@" > "\$f.args"
exec "$PWD/build/lisarun.real" --rom-trace "\$f" "\$@"
WRAP
chmod +x build/lisarun
touch build/lisarun        # newer than the sources: the scripts' make leaves it
fail=0
# Run each script, with a short name for its traces.
for s in "${SCRIPTS[@]}"; do
  tag=$(echo "$s" | sed 's/^env WIDGET=1 /widget-/; s#scripts/##; s/\.sh//; s/make //; s/[ /]/-/g')
  echo "== $s"
  if CENSUS_TAG=$tag bash -c "$s" > "build/romtrace-$tag.out" 2>&1; then echo "ok"; else echo "FAILED (build/romtrace-$tag.out)"; fail=1; fi
done
# Sum up.
python3 -I scripts/rom-census.py "$OUT" > "$OUT/report.txt"
echo "summary: $OUT/report.txt"
exit $fail
