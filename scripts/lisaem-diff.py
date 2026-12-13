#!/usr/bin/env python3
"""lisaem-diff.py - compare lisarun's instruction trace with LisaEm's.

    scripts/lisaem-diff.py LISAEM_TRACELOG LISARUN_TRACE [--resync N]

LISAEM_TRACELOG is a LisaEm tracelog (a build with --with-tracelog
--with-trace-on-start writes lisaem-output.NNN-*.txt); its instruction
lines start "C/PPPPPPPP (": the MMU context and the PC. LISARUN_TRACE is
lisarun --trace output (one line per step, the PC first). Both are read
as streams, so multi-gigabyte logs are fine.

The PCs are compared in step. At the first difference the script reports
it with the instructions before it, then (with --resync N, default 2000)
looks up to N instructions ahead in each trace for the next point where
both run the same 8 PCs in a row, and carries on from there; a
difference that is only timing (one emulator takes an interrupt or
leaves a polling loop a few instructions earlier) resynchronises at
once. At the end it prints how many instructions matched, the
divergences, and the PC ranges where they happened.

LisaEm is GPL v3: this reads its output, never its code (house rules,
docs/handoff-opencode.md).

Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
"""
import argparse
import collections
import re
import sys

LE = re.compile(rb'^([0-9])/([0-9a-f]{8}) \(')


def lisaem_pcs(path):
    with open(path, 'rb') as f:
        for line in f:
            m = LE.match(line)
            if m:
                yield int(m.group(2), 16) & 0xFFFFFF


def lisarun_pcs(path):
    with open(path, 'rb') as f:
        for line in f:
            p = line.split(None, 1)
            if p and len(p[0]) == 6:
                try:
                    yield int(p[0], 16)
                except ValueError:
                    pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('lisaem')
    ap.add_argument('lisarun')
    ap.add_argument('--resync', type=int, default=2000)
    ap.add_argument('--max-divergences', type=int, default=50)
    ap.add_argument('--context', type=int, default=6)
    ap.add_argument('--print', type=int, default=10)
    a = ap.parse_args()
    le, lr = lisaem_pcs(a.lisaem), lisarun_pcs(a.lisarun)
    bufa, bufb = collections.deque(), collections.deque()
    hist = collections.deque(maxlen=a.context)
    matched = 0
    divs = []
    ia = ib = 0

    def fill(buf, it, n):
        while len(buf) < n:
            try:
                buf.append(next(it))
            except StopIteration:
                return False
        return True

    while True:
        okA, okB = fill(bufa, le, 1), fill(bufb, lr, 1)
        if not (okA and okB):
            break
        if bufa[0] == bufb[0]:
            hist.append(bufa[0])
            bufa.popleft(); bufb.popleft()
            ia += 1; ib += 1; matched += 1
            continue
        divs.append((ia, ib, bufa[0], bufb[0], list(hist)))
        if len(divs) <= a.print:
            print('divergence %d at LisaEm instruction %d / lisarun step %d: LisaEm %06X, lisarun %06X; before: %s'
                  % (len(divs), ia, ib, bufa[0], bufb[0], ' '.join('%06X' % p for p in hist)))
        if len(divs) >= a.max_divergences:
            break
        fill(bufa, le, a.resync + 8)
        fill(bufb, lr, a.resync + 8)
        la, lb = list(bufa), list(bufb)
        found = None
        index = {}
        for j in range(len(lb) - 8):
            index.setdefault(tuple(lb[j:j + 8]), j)
        best = None
        for i in range(len(la) - 8):
            j = index.get(tuple(la[i:i + 8]))
            if j is not None and (best is None or i + j < best[0] + best[1]):
                best = (i, j)
        found = best
        if found is None:
            print('no resynchronisation within %d instructions; stopping' % a.resync)
            break
        i, j = found
        for _ in range(i):
            bufa.popleft()
        for _ in range(j):
            bufb.popleft()
        ia += i; ib += j
    print('matched %d instructions; %d divergences' % (matched, len(divs)))
    where = collections.Counter('%04X..' % (d[3] >> 8) for d in divs)
    if divs:
        print('divergences by lisarun PC page: ' + ', '.join('%s %d' % kv for kv in where.most_common(12)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
