#!/usr/bin/env python3
"""lisaem-diff.py - compare lisarun's instruction trace with LisaEm's.

    scripts/lisaem-diff.py LISAEM_TRACELOG LISARUN_TRACE [--resync N]
        [--resync-max N] [--anchor-skip N] [--mmu-context] [--sync-pc HEX]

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

The window widens (x8 each time, up to --resync-max, default 8M) before
giving up. With --anchor-skip N, a detour longer than that on LisaEm's
side (its Startup From menu) is stepped over: N lisarun steps are
skipped and LisaEm's trace is read ahead to the next place it runs
lisarun's next 8 PCs. --mmu-context compares the MMU context with the PC
(LisaEm's number: 0 setup, 1 supervisor, 2-4 user contexts 1-3; the
lisarun file then holds "PC SR CTX SETUP", fields 1 and 19-21 of
--trace; scripts/lisaem-compare.sh makes it), and --sync-pc starts both
where they first reach a PC. Divergences that resynchronise within
--small (64) instructions on both sides are counted apart from the rest.

LisaEm is GPL v3: this reads its output, never its code (house rules,
docs/handoff-opencode.md).

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import argparse
import collections
import itertools
import re
import sys

# The start of an instruction line in LisaEm's log: context and PC.
LE = re.compile(rb'^([0-9])/([0-9a-f]{8}) \(')


def lisaem_pcs(path, context=False):
    """PCs, or with CONTEXT (context << 24) | PC: LisaEm's context number
    is 0 in setup mode, else the MMU context + 1."""
    with open(path, 'rb') as f:
        for line in f:
            m = LE.match(line)
            if m:
                pc = int(m.group(2), 16) & 0xFFFFFF
                yield (int(m.group(1)) << 24 | pc) if context else pc


def lisarun_pcs(path, context=False):
    """PCs from a lisarun --trace, or from its first column; with CONTEXT
    the file holds "PC SR CTX SETUP" (fields 1, 19, 20 and 21 of the
    trace), turned into LisaEm's numbering: 0 in setup mode, 1 in
    supervisor mode (context 0), else the selected context + 1."""
    with open(path, 'rb') as f:
        for line in f:
            p = line.split()
            if p and len(p[0]) == 6:
                try:
                    pc = int(p[0], 16)
                except ValueError:
                    continue
                # Turn the four fields into LisaEm's one number.
                if context:
                    if p[3] == b'1':
                        ctx = 0
                    elif int(p[1], 16) & 0x2000:
                        ctx = 1
                    else:
                        ctx = int(p[2]) + 1
                    pc |= ctx << 24
                yield pc


def resync(bufa, bufb, window):
    """The nearest point (i, j), smallest i + j, where both traces run the
    same 8 PCs; None if there is none in the first WINDOW of each."""
    # Look at 8 PCs of 4 bytes each as one piece of 32 bytes. index knows
    # where each piece first comes up in the second trace.
    la = b''.join(p.to_bytes(4, 'big') for p in itertools.islice(bufa, window + 8))
    lb = b''.join(p.to_bytes(4, 'big') for p in itertools.islice(bufb, window + 8))
    index = {}
    for j in range(len(lb) // 4 - 8):
        index.setdefault(lb[4 * j:4 * j + 32], j)
    best = None
    # Try the first trace from the start on. When i alone is more than the
    # best sum so far, nothing better can come.
    for i in range(len(la) // 4 - 8):
        if best is not None and i >= best[0] + best[1]:
            break
        j = index.get(la[4 * i:4 * i + 32])
        if j is not None and (best is None or i + j < best[0] + best[1]):
            best = (i, j)
    return best


def main():
    """Walks through both traces side by side and reports where they part."""
    ap = argparse.ArgumentParser()
    ap.add_argument('lisaem')
    ap.add_argument('lisarun')
    ap.add_argument('--resync', type=int, default=2000)
    ap.add_argument('--resync-max', type=int, default=8000000,
                    help='widen the search window (x8 each time) up to this many instructions')
    ap.add_argument('--anchor-skip', type=int, default=0,
                    help='when the window finds nothing, skip this many lisarun steps and scan LisaEm ahead for them')
    ap.add_argument('--scan-max', type=int, default=2000000000)
    ap.add_argument('--mmu-context', action='store_true',
                    help='compare the MMU context with the PC (lisarun file: PC SR CTX SETUP)')
    ap.add_argument('--sync-pc', metavar='HEX',
                    help='start comparing where each trace first reaches this PC')
    ap.add_argument('--small', type=int, default=64)
    ap.add_argument('--print-big', type=int, default=20)
    ap.add_argument('--max-divergences', type=int, default=50)
    ap.add_argument('--context', type=int, default=6)
    ap.add_argument('--print', type=int, default=10)
    a = ap.parse_args()
    # Both are read as they are needed. The two buffers hold what was read
    # ahead.
    le, lr = lisaem_pcs(a.lisaem, a.mmu_context), lisarun_pcs(a.lisarun, a.mmu_context)
    bufa, bufb = collections.deque(), collections.deque()
    if a.sync_pc is not None:
        # Start both where they first reach this PC (after the ROM's
        # menus, which the two go through differently).
        want = int(a.sync_pc, 16)
        skipped = []
        for it in (le, lr):
            n = 0
            for p in it:
                if p & 0xFFFFFF == want:
                    (bufa if it is le else bufb).append(p)
                    break
                n += 1
            skipped.append(n)
        print('synchronised at %06X: skipped LisaEm %d instructions, lisarun %d steps' % (want, skipped[0], skipped[1]))
    # What to report: the last PCs, how many agreed, the differences, the long
    # jumps, and how far each search had to skip.
    hist = collections.deque(maxlen=a.context)
    matched = 0
    divs = []
    jumps = []
    ctx_only = 0
    skips = []
    ia = ib = 0

    def fill(buf, it, n):
        """Fills a buffer up to n entries. False when its trace has ended."""
        while len(buf) < n:
            try:
                buf.append(next(it))
            except StopIteration:
                return False
        return True

    # The main loop: as long as both agree, only count.
    while True:
        okA, okB = fill(bufa, le, 1), fill(bufb, lr, 1)
        if not (okA and okB):
            break
        if bufa[0] == bufb[0]:
            hist.append(bufa[0])
            bufa.popleft(); bufb.popleft()
            ia += 1; ib += 1; matched += 1
            continue
        # They differ. Note where, and show the first of them.
        divs.append((ia, ib, bufa[0], bufb[0], list(hist)))
        if bufa[0] & 0xFFFFFF == bufb[0] & 0xFFFFFF:
            ctx_only += 1
        if len(divs) <= a.print:
            print('divergence %d at LisaEm instruction %d / lisarun step %d: LisaEm %06X, lisarun %06X; before: %s'
                  % (len(divs), ia, ib, bufa[0], bufb[0], ' '.join('%06X' % p for p in hist)))
        if len(divs) >= a.max_divergences:
            break
        # Look for the place where they meet again, in a window that grows.
        found = None
        window = a.resync
        while True:
            fill(bufa, le, window + 8)
            fill(bufb, lr, window + 8)
            found = resync(bufa, bufb, window)
            if found is not None or window >= a.resync_max:
                break
            window = min(window * 8, a.resync_max)
        if found is None and a.anchor_skip:
            # A long detour on one side (LisaEm's Startup From menu): skip
            # ANCHOR_SKIP lisarun steps, then stream LisaEm forward, without
            # keeping it, to the next place it runs lisarun's next 8 PCs.
            fill(bufb, lr, a.anchor_skip + 8)
            if len(bufb) >= a.anchor_skip + 8:
                for _ in range(a.anchor_skip):
                    bufb.popleft()
                anchor = list(itertools.islice(bufb, 8))
                win = collections.deque(maxlen=8)
                skipped = 0
                while skipped < a.scan_max:
                    if not fill(bufa, le, 1):
                        break
                    win.append(bufa.popleft())
                    skipped += 1
                    if len(win) == 8 and list(win) == anchor:
                        break
                if list(win) == anchor:
                    for p in reversed(win):
                        bufa.appendleft(p)
                    skipped -= 8
                    print('jumped: LisaEm %d instructions, lisarun %d steps, to %06X'
                          % (skipped, a.anchor_skip, anchor[0]))
                    jumps.append((skipped, a.anchor_skip))
                    ia += skipped; ib += a.anchor_skip
                    continue
        if found is None:
            print('no resynchronisation within %d instructions; stopping' % window)
            break
        # Skip in both traces up to where they meet.
        i, j = found
        skips.append((i, j, divs[-1][3]))
        for _ in range(i):
            bufa.popleft()
        for _ in range(j):
            bufb.popleft()
        ia += i; ib += j
    # The summary. Small differences are only in timing; the long ones are
    # worth a look and are listed.
    print('matched %d instructions; %d divergences; %d jumps' % (matched, len(divs), len(jumps)))
    print('LisaEm instructions read %d, lisarun steps read %d' % (ia + len(bufa), ib + len(bufb)))
    if a.mmu_context:
        print('%d divergences at the same PC in a different MMU context' % ctx_only)
    small = sum(1 for i, j, _ in skips if max(i, j) <= a.small)
    print('%d divergences resynchronised within %d instructions on both sides (a loop going round a different'
          ' number of times, an interrupt taken a few instructions apart); %d took longer'
          % (small, a.small, len(skips) - small))
    big = sorted((s for s in skips if max(s[0], s[1]) > a.small), key=lambda s: -max(s[0], s[1]))
    for i, j, pc in big[:a.print_big]:
        print('  at lisarun %06X: LisaEm skipped %d, lisarun %d' % (pc, i, j))
    where = collections.Counter('%04X..' % (d[3] >> 8) for d in divs)
    if divs:
        print('divergences by lisarun PC page: ' + ', '.join('%s %d' % kv for kv in where.most_common(12)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
