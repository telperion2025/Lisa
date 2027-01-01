#!/usr/bin/env bash
# check-workshop-disks.sh - the M4 "Workshop: disk N boots" steps for
# disks 2-9: each Workshop 3.0 diskette, put in a Lisa 2/5 started up from
# the Workshop's ProFile, mounts and lists inside the Workshop.
#
#   scripts/check-workshop-disks.sh [HD_IMAGE]  (default build/workshop-hd.img,
#                                                made by install-workshop.sh
#                                                if missing)
#
# Only disk 1 of the set starts up a Lisa; disks 2-9 are volumes the
# Workshop reads once it is running. For each disk, from a copy of the
# installed ProFile: start up from the hard disk (boot ROM, no forcing),
# insert the diskette, FILE-MGR Online, then List -#13-= (the lower
# drive) and every further page with SPACE. The screens are read back as
# text (scripts/screen-text.py) and the check passes when:
#
#   - Online shows #13 LOWER "Workshop Pascal N 3.0", 772 blocks;
#   - the listing has files, every name in it (truncated ones by prefix)
#     is in the disk image's own bytes, and every row has a size and two
#     dates;
#   - its "blocks free out of 772" agrees with Online's FreeBlks;
#   - no error other than Online's lookup of the absent #11.
#
# Screens and their text go to build/workshop-disks/.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The installed Workshop, and the diskettes.
HD=${1:-build/workshop-hd.img}
WS="$HOME/mirrors/bitsavers-lisa/bits/workshop_3.0"
OUT=build/workshop-disks
[ -n "${LISARUN_NOBUILD:-}" ] || make -s build/lisarun
[ -f "$HD" ] || scripts/install-workshop.sh "$HD"
mkdir -p "$OUT"

type_text() { python3 -I scripts/lisa-type.py "$1"; }

# All eight disks at the same time, each with its own copy of the hard disk.
for n in 2 3 4 5 6 7 8 9; do
  disk=$(ls "$WS"/688-00*_Pascal_Workshop_3.0_$n.dc42)
  cp "$HD" "$OUT/hd-$n.img"
  {
    echo "55000000 insert $disk"     # at the Workshop command line
    type_text F                      # FILE-MGR
    echo "+20000000 key 7E down"; echo "+30000 key 7E up"
    type_text O                      # Online
    echo "+15000000 screen $OUT/online-$n.pbm"
    type_text ' L'                   # SPACE past the #11 error, List
    echo "+10000000 key 7E down"; echo "+30000 key 7E up"
    type_text $'-#13-=\n'
    echo "+20000000 screen $OUT/list-$n-1.pbm"
    type_text ' '                    # next page (if any)
    echo "+15000000 screen $OUT/list-$n-2.pbm"
  } > "$OUT/disk-$n.input"
  build/lisarun --disk '' --hd "$OUT/hd-$n.img" --no-forcing \
    --input "$OUT/disk-$n.input" --steps 200000000 > "$OUT/disk-$n.log" 2>&1 &
done
wait

# Read the screens and compare them with what is on the images.
python3 -I - "$OUT" "$WS" <<'EOF'
import glob, importlib.util, os, re, sys
out, ws = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("st", "scripts/screen-text.py")
st = importlib.util.module_from_spec(spec); spec.loader.exec_module(st)
font = st.load_font()
ROW = re.compile(r"^ (.{24})\s*(\d+)\s+(\d+)\s+(\d\d/\d\d/\d\d-\d\d:\d\d)"
                 r"\s+(\d\d/\d\d/\d\d-\d\d:\d\d)")
ok = True
print("%-4s %-24s %6s %5s %6s  %s" % ("DISK", "VOLUME", "FILES", "FREE",
                                       "PAGES", "RESULT"))
for n in range(2, 10):
    image = open(glob.glob(os.path.join(
        ws, "688-00*_Pascal_Workshop_3.0_%d.dc42" % n))[0], "rb").read()
    problems = []
    online = st.text(os.path.join(out, "online-%d.pbm" % n), font)
    with open(os.path.join(out, "online-%d.txt" % n), "w") as f:
        f.write("\n".join(online) + "\n")
    vol = [l for l in online if l.startswith(" #13 ")]
    m = vol and re.match(r" #13\s+LOWER\s+(Workshop Pascal (\d) 3\.0)\s+"
                         r"(\d+)\s+(\d+)\s+(\d+)", vol[0])
    if not m:
        problems.append("Online has no #13 LOWER Workshop volume")
        volname, free = "?", None
    else:
        volname, free = m.group(1), int(m.group(4))
        if int(m.group(2)) != n:
            problems.append("Online shows disk %s" % m.group(2))
        if int(m.group(3)) != 772:
            problems.append("volume size %s" % m.group(3))
        if volname.encode() not in image:
            problems.append("volume name not in the image")
    errors = [l for l in online if "Error number" in l]
    if any("-#11" not in l for l in errors):
        problems.append("Online: " + errors[0].strip())
    names, pages, listed_free = [], 0, None
    for page in (1, 2):
        lines = st.text(os.path.join(out, "list-%d-%d.pbm" % (n, page)), font)
        with open(os.path.join(out, "list-%d-%d.txt" % (n, page)), "w") as f:
            f.write("\n".join(lines) + "\n")
        if page > 1 and not any(ROW.match(l) for l in lines):
            break
        pages += 1
        for l in lines:
            r = ROW.match(l)
            if r:
                names.append(r.group(1).rstrip())
            fm = re.match(r"^ (\d+) blocks free out of (\d+)", l)
            if fm:
                listed_free = int(fm.group(1))
                if int(fm.group(2)) != 772:
                    problems.append("listing says out of %s" % fm.group(2))
            if "Error" in l:
                problems.append("List: " + l.strip())
        if listed_free is not None:
            break
    if not names:
        problems.append("no files listed")
    for name in names:
        if "?" in name:
            problems.append("unread name %r" % name)
        elif name.rstrip("…").encode() not in image:
            problems.append("%r not in the image" % name)
    if listed_free is None:
        problems.append("no blocks-free line after %d pages" % pages)
    elif free is not None and listed_free != free:
        problems.append("List free %d, Online %d" % (listed_free, free))
    result = "ok" if not problems else "FAIL: " + "; ".join(problems)
    ok &= not problems
    print("%-4d %-24s %6d %5s %6d  %s" % (n, volname, len(names),
          "?" if free is None else free, pages, result))
print("check-workshop-disks: " + ("passed" if ok else "FAILED"))
sys.exit(0 if ok else 1)
EOF
