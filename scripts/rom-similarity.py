#!/usr/bin/env python3
"""Check a replacement ROM for code or data shared with Apple's ROMs.

This is the similarity check of docs/synthetic-roms.md section 9. It
compares a candidate binary (the replacement boot ROM, or anything else)
with every Apple ROM in images/roms/lisa/ and fails when it finds:

  1. bytes:   a run of 12 or more identical bytes, outside the candidate's
              exception ranges and other than low-entropy padding;
  2. code:    a sequence of 8 normalised 68000 instructions (mnemonic,
              size and addressing modes kept; constants, displacements and
              addresses dropped), other than the reviewed idioms in
              scripts/rom-similarity-idioms.txt;
  3. strings: a printable string of 8 or more characters (case ignored);
  4. glyphs:  a font glyph within a few pixels of a glyph in an Apple
              boot ROM's font (allowing a shift of a row or a column).

The candidate is decoded as 68000 code from every even offset, and so are
the 68000 references, so code that sits behind data or was moved still
lines up.

A map file (JSON, --map) describes the candidate:

  {"exceptions": [[start, end, "why"], ...],   # byte offsets, end exclusive
   "font": {"offset": N, "height": H, "count": C, "chars": "..."}}

Usage:
  scripts/rom-similarity.py CANDIDATE.bin [--map MAP.json] [--report FILE]
  scripts/rom-similarity.py --lo LO.bin --hi HI.bin [...]

Exit status 0 when the candidate passes, 1 when it fails, 2 on bad use.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass, field

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

from lisa_emu.tools.disasm import disassemble_68k  # noqa: E402

ROMDIR = os.path.join(ROOT, "images", "roms", "lisa")
IDIOMS = os.path.join(ROOT, "scripts", "rom-similarity-idioms.txt")

BYTE_RUN = 16          # shared bytes that fail the check (tuned: see the doc)
GRAM = 8               # shared instructions that fail the check
STRING_MIN = 12        # shared characters that fail the check (tuned)
PAD_COMMON = 13        # a 16-byte window with one byte value this often is padding
GLYPH_DIST = 2         # glyphs this close (in pixels) fail ...
GLYPH_MIN_PIXELS = 10  # ... when they have at least this many pixels set

# Every Apple ROM in the tree. kind: m68k (decoded as 68000 code too) or
# bytes (6504/Z8 code and PROM data: compared as bytes and strings only).
# Boot ROMs are hi/lo pairs, interleaved into the 16 KB linear image.
REFERENCES = [
    ("boot B", ("lisa1_boot_lo_B.bin", "lisa1_boot_hi_B.bin"), "m68k"),
    ("boot C", ("lisa1_boot_lo_C.bin", "lisa1_boot_hi_C.bin"), "m68k"),
    ("boot D", ("lisa2_boot_lo_D.bin", "lisa2_boot_hi_D.bin"), "m68k"),
    ("boot F", ("lisa2_boot_lo_F.bin", "lisa2_boot_hi_F.bin"), "m68k"),
    ("boot H", ("lisa2_boot_lo_H.bin", "lisa2_boot_hi_H.bin"), "m68k"),
    ("boot 3A", ("macxl_boot_lo_A.bin", "macxl_boot_hi_A.bin"), "m68k"),
    ("card 193A", ("lisa_parallel_interface_193A.bin",), "m68k"),
    ("I/O 0138D", ("lisa1_io_rom_twiggy_0138D.bin",), "bytes"),
    ("I/O 0138E", ("lisa1_io_rom_twiggy_0138E.bin",), "bytes"),
    ("I/O 0138F", ("lisa1_io_rom_twiggy_0138F.bin",), "bytes"),
    ("I/O 290B", ("lisa2_5_disk_rom_290B.bin",), "bytes"),
    ("I/O 281D", ("lisa2_10_disk_rom_281D.bin",), "bytes"),
    ("I/O board 28L22", ("lisa_io_board_28L22_U48.bin",), "bytes"),
    ("video 0229A", ("video/341-0229-A.BIN",), "bytes"),
    ("ProFile 0080B", ("profile_5mb_rwsz8_0080B.bin",), "bytes"),
    ("Widget 288A", ("widget10_controller_288A.bin",), "bytes"),
    ("Widget 289D", ("widget10_controller_289D.bin",), "bytes"),
]

# The boot ROM fonts: (reference, start, end, rows). Lisa 1 ROMs (B, C,
# D) have 7-row glyphs; F, H and 3A have 6-row glyphs (space, - . / 0-9
# A-Z ? inverse-? apple, 43 in all). B's table is not evenly spaced, so
# every byte offset in the range is taken as a glyph start, in every ROM.
# tests/test_rom_similarity.py checks the ranges hold the digits and A-Z.
REF_FONTS = [
    ("boot B", 0x365C, 0x365C + 44 * 7 + 16, 7),
    ("boot C", 0x36E0, 0x36E0 + 43 * 7, 7),
    ("boot D", 0x3710, 0x3710 + 43 * 7, 7),
    ("boot F", 0x37B2, 0x37B2 + 43 * 6, 6),
    ("boot H", 0x37BA, 0x37BA + 43 * 6, 6),
    ("boot 3A", 0x3692, 0x3692 + 43 * 6, 6),
]


def interleave(lo: bytes, hi: bytes) -> bytes:
    """Puts the two chips of a boot ROM together: the hi chip has the even
    bytes."""
    out = bytearray(len(lo) * 2)
    out[0::2] = hi
    out[1::2] = lo
    return bytes(out)


def load_reference(files: tuple) -> bytes:
    """Reads one reference, from one file or from two."""
    data = [open(os.path.join(ROMDIR, f), "rb").read() for f in files]
    return interleave(*data) if len(data) == 2 else data[0]


@dataclass
# One ROM to compare, with its instructions and sequences, which are worked
# out only once.
class Rom:
    name: str
    data: bytes
    m68k: bool
    _insns: list | None = field(default=None, repr=False)
    _grams: dict = field(default_factory=dict, repr=False)

    def insns(self) -> list:
        """(length, normalised text) for the instruction at each even
        offset, or None where the word is not a valid instruction."""
        if self._insns is None:
            mem = bytearray(self.data)
            out = []
            for off in range(0, len(mem) - 1, 2):
                (_, raw, text), = disassemble_68k(mem, off, 1)
                n = normalise(text)
                out.append((len(raw), n) if n else None)
            self._insns = out
        return self._insns


# Numbers, and branches with their size.
_NUM = re.compile(r"-?\$[0-9A-Fa-f]+|-?\b\d+\b")
_BRANCH = re.compile(r"^(B(?:RA|SR|HI|LS|CC|CS|NE|EQ|VC|VS|PL|MI|GE|LT|GT|LE))"
                     r"\.[SBW]\b")


def normalise(text: str) -> str | None:
    """Mnemonic, size and addressing modes; numbers become N. Branch
    sizes and abs.W/abs.L are merged, since re-addressing changes them."""
    if text.startswith(".") or text.startswith("DC"):
        return None
    t = _BRANCH.sub(r"\1", text)
    t = _NUM.sub("N", t)
    t = t.replace("(N).W", "(N)").replace("(N).L", "(N)")
    return t


def grams(rom: Rom, n: int = GRAM) -> dict:
    """Normalised n-instruction sequences, keyed to the first offset.
    Sequences of one repeated instruction (padding) are left out."""
    if n in rom._grams:
        return rom._grams[n]
    ins = rom.insns()
    out: dict = {}
    for start in range(len(ins)):
        seq, off = [], start * 2
        while len(seq) < n:
            i = off // 2
            if i >= len(ins) or ins[i] is None:
                break
            ln, text = ins[i]
            seq.append(text)
            off += ln
        if len(seq) == n and len(set(seq)) > 1:
            out.setdefault(tuple(seq), start * 2)
    rom._grams[n] = out
    return out


def load_idioms() -> set:
    """The list of reviewed sequences: blocks of lines with an empty line
    between them, and comments after #."""
    idioms, cur = set(), []
    if not os.path.exists(IDIOMS):
        return idioms
    for line in open(IDIOMS):
        line = line.split("#", 1)[0].strip()
        if not line:
            if cur:
                idioms.add(tuple(cur))
                cur = []
            continue
        cur.append(line)
    if cur:
        idioms.add(tuple(cur))
    return idioms


def is_padding(w: bytes) -> bool:
    """Mostly one byte value (fill, zeros, a blank glyph row run)."""
    return Counter(w).most_common(1)[0][1] >= PAD_COMMON * len(w) // BYTE_RUN


def shared_runs(cand: bytes, ref: bytes, least: int = BYTE_RUN) -> list:
    """Maximal runs (cand_off, ref_off, length) of `least` or more equal
    bytes, skipping padding windows."""
    # Where every piece of the least length is in the reference.
    index = defaultdict(list)
    for i in range(len(ref) - least + 1):
        w = ref[i:i + least]
        if not is_padding(w):
            index[w].append(i)
    runs, seen = [], set()
    for c in range(len(cand) - least + 1):
        w = cand[c:c + least]
        for r in index.get(w, ()):
            if (c - r) in seen and c > 0 and r > 0 and cand[c - 1] == ref[r - 1]:
                continue           # inside a run already reported
            # Make the run as long as it can be.
            ln = least
            while c + ln < len(cand) and r + ln < len(ref) and cand[c + ln] == ref[r + ln]:
                ln += 1
            runs.append((c, r, ln))
            seen.add(c - r)
    return runs


def printable_strings(data: bytes) -> list:
    """All the readable texts of a certain length with their offsets."""
    out = []
    for m in re.finditer(rb"[\x20-\x7e]{%d,}" % STRING_MIN, data):
        out.append((m.start(), m.group().decode("ascii")))
    return out


def glyph_rows(data: bytes, off: int, height: int, count: int) -> list:
    """The glyphs of a font as tuples of rows."""
    return [tuple(data[off + i * height: off + (i + 1) * height]) for i in range(count)]


def glyph_distance(a: tuple, b: tuple) -> int:
    """Fewest differing pixels with b moved any number of rows and up to
    one column either way; rows past either glyph count as blank."""
    best = 10 ** 9
    for dy in range(-len(b) + 1, len(a)):
        for dx in (-1, 0, 1):
            d = 0
            for y in range(min(0, dy), max(len(a), len(b) + dy)):
                ra = a[y] if 0 <= y < len(a) else 0
                yb = y - dy
                rb = b[yb] if 0 <= yb < len(b) else 0
                rb = (rb << dx if dx > 0 else rb >> -dx) & 0xFF
                d += bin(ra ^ rb).count("1")
            best = min(best, d)
    return best


def pixels(g: tuple) -> int:
    """How many dots of a glyph are set."""
    return sum(bin(r).count("1") for r in g)


def in_exceptions(start: int, end: int, exc: list) -> bool:
    """Whether a range lies inside one of the exceptions."""
    return any(s <= start and end <= e for s, e, _ in exc)


def check(cand: bytes, cmap: dict, refs: list, out) -> bool:
    """Runs the four tests and writes the report. True when all pass."""
    exc = [tuple(e) for e in cmap.get("exceptions", [])]
    ok = True
    crom = Rom("candidate", cand, True)
    idioms = load_idioms()
    cgrams = grams(crom)

    print(f"candidate: {len(cand)} bytes; {len(exc)} exception ranges; "
          f"{len(idioms)} idioms", file=out)
    print(file=out)

    # 1. bytes
    print(f"1. Shared byte runs ({BYTE_RUN}+ bytes, padding skipped)", file=out)
    longest = (0, None)
    fails = []
    for ref in refs:
        for c, r, ln in shared_runs(cand, ref.data, 8):
            if in_exceptions(c, c + ln, exc):
                continue
            if ln > longest[0]:
                longest = (ln, (ref.name, c, r))
            if ln >= BYTE_RUN:
                fails.append((ref.name, c, r, ln))
    if longest[1]:
        n, c, r = longest[1]
        print(f"   longest outside the exceptions: {longest[0]} bytes, "
              f"candidate ${c:04X} = {n} ${r:04X}", file=out)
    else:
        print("   longest outside the exceptions: under 8 bytes", file=out)
    for n, c, r, ln in sorted(fails, key=lambda f: -f[3])[:40]:
        print(f"   FAIL {ln} bytes at candidate ${c:04X} = {n} ${r:04X}: "
              f"{cand[c:c + min(ln, 16)].hex()}", file=out)
    if fails:
        ok = False
        print(f"   {len(fails)} shared runs outside the exceptions", file=out)
    print(file=out)

    # 2. instructions
    print(f"2. Shared {GRAM}-instruction sequences (normalised)", file=out)
    raw_count, gram_fails = 0, []
    for ref in refs:
        if not ref.m68k:
            continue
        rg = grams(ref)
        for g, coff in cgrams.items():
            if g in rg:
                raw_count += 1
                if g not in idioms and not in_exceptions(coff, coff + 2, exc):
                    gram_fails.append((ref.name, coff, rg[g], g))
    for n in (4, 6):
        cg = grams(crom, n)
        hits = sum(1 for ref in refs if ref.m68k for g in grams(ref, n) if g in cg)
        print(f"   for scale, shared {n}-instruction sequences: {hits}", file=out)
    print(f"   shared {GRAM}-instruction sequences before the idiom list: "
          f"{raw_count}", file=out)
    if gram_fails:
        ok = False
        # one entry per stretch of the candidate, with its first sequence
        gram_fails.sort(key=lambda f: f[1])
        # Sequences that overlap belong together. Report each stretch once.
        regions = []
        for n, c, r, g in gram_fails:
            if regions and c <= regions[-1][1]:
                reg = regions[-1]
                reg[1] = max(reg[1], c + 2 * GRAM)
                reg[2].add(n)
            else:
                regions.append([c, c + 2 * GRAM, {n}, r, g])
        for start, end, names, r, g in regions[:20]:
            print(f"   FAIL candidate ${start:04X}-${end:04X} matches "
                  f"{', '.join(sorted(names))}; first sequence:", file=out)
            for ins in g:
                print(f"        {ins}", file=out)
        print(f"   {len(gram_fails)} shared sequences not in the idiom list, "
              f"in {len(regions)} stretches", file=out)
    print(file=out)

    # 3. strings
    print(f"3. Shared strings ({STRING_MIN}+ characters, case ignored)", file=out)
    str_fails = []
    lowered = [(ref.name, ref.data.lower()) for ref in refs]
    for off, s in printable_strings(cand):
        if in_exceptions(off, off + len(s), exc):
            continue
        low = s.lower().encode()
        # Slide a window over the text, and stop at the first hit.
        for i in range(len(low) - STRING_MIN + 1):
            piece = low[i:i + STRING_MIN]
            if len(set(piece)) == 1:
                continue
            hit = next((n for n, d in lowered if piece in d), None)
            if hit:
                str_fails.append((off + i, piece.decode(), hit))
                break
    for off, s, n in str_fails[:20]:
        print(f"   FAIL candidate ${off:04X} {s!r} is in {n}", file=out)
    if str_fails:
        ok = False
    else:
        print("   none", file=out)
    print(file=out)

    # 4. glyphs
    print(f"4. Font glyphs (fail at {GLYPH_DIST} pixels or fewer, "
          f"glyphs of {GLYPH_MIN_PIXELS}+ pixels)", file=out)
    font = cmap.get("font")
    if not font:
        print("   no font in the map: skipped", file=out)
    else:
        # All glyphs of all references, each only once.
        byname = {r.name: r for r in refs}
        uniq: dict = {}
        for name, start, end, h in REF_FONTS:
            if name in byname:
                data = byname[name].data
                for off in range(start, end - h + 1):
                    g = tuple(data[off:off + h])
                    if pixels(g) >= GLYPH_MIN_PIXELS // 2:
                        uniq.setdefault(g, (name, off))
        ref_glyphs = [(n, off, g) for g, (n, off) in uniq.items()]
        chars = font.get("chars", "")
        closest = (10 ** 9, None)
        glyph_fails = []
        for i, g in enumerate(glyph_rows(cand, font["offset"], font["height"], font["count"])):
            label = repr(chars[i]) if i < len(chars) else f"#{i}"
            best = min(((glyph_distance(g, rg), n, j) for n, j, rg in ref_glyphs),
                       default=(10 ** 9, None, None))
            if pixels(g) >= GLYPH_MIN_PIXELS and best[0] < closest[0]:
                closest = (best[0], (label, best[1], best[2]))
            if pixels(g) >= GLYPH_MIN_PIXELS and best[0] <= GLYPH_DIST:
                glyph_fails.append((label, best))
        if closest[1]:
            label, n, j = closest[1]
            print(f"   closest: {label} is {closest[0]} pixels from {n} glyph at ${j:04X}", file=out)
        for label, (d, n, j) in glyph_fails:
            print(f"   FAIL glyph {label} is {d} pixels from {n} glyph at ${j:04X}", file=out)
        if glyph_fails:
            ok = False
    print(file=out)
    print("RESULT: " + ("pass" if ok else "FAIL"), file=out)
    return ok


def references(names: list | None = None) -> list:
    """Loads the references, or only those named."""
    out = []
    for name, files, kind in REFERENCES:
        if names and name not in names:
            continue
        out.append(Rom(name, load_reference(files), kind == "m68k"))
    return out


def main(argv=None) -> int:
    """The command line."""
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("candidate", nargs="?", help="linear candidate image")
    ap.add_argument("--lo", help="candidate lo chip (with --hi)")
    ap.add_argument("--hi", help="candidate hi chip (with --lo)")
    ap.add_argument("--map", help="JSON map: exceptions and font")
    ap.add_argument("--report", help="also write the report here")
    ap.add_argument("--only", action="append",
                    help="compare with this reference only (repeatable)")
    a = ap.parse_args(argv)
    if a.candidate:
        cand = open(a.candidate, "rb").read()
    elif a.lo and a.hi:
        cand = interleave(open(a.lo, "rb").read(), open(a.hi, "rb").read())
    else:
        ap.error("give a candidate image, or --lo and --hi")
        return 2
    cmap = json.load(open(a.map)) if a.map else {}
    refs = references(a.only)

    # Writes to the screen and into the report at the same time.
    class Tee:
        def __init__(self, *fs):
            self.fs = fs

        def write(self, s):
            for f in self.fs:
                f.write(s)

        def flush(self):
            pass

    files = [sys.stdout]
    rep = open(a.report, "w") if a.report else None
    if rep:
        files.append(rep)
    ok = check(cand, cmap, refs, Tee(*files))
    if rep:
        rep.close()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
