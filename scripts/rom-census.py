#!/usr/bin/env python3
"""rom-census.py - summarise lisarun --rom-trace logs (stage 0 of
docs/synthetic-roms.md): which boot ROM entries each run called and with
what registers, which ROM and serial-number addresses code outside the ROM
read, and which low-memory bytes it read that only the ROM had written.

    python3 -I scripts/rom-census.py DIR    (DIR holds NNN-TAG.log and NNN-TAG.log.args)

Copyright (c) 2026 telperion2025. MIT licence (see LICENSE)."""
import sys, glob, os, collections

NAMES = ['D%d' % i for i in range(8)] + ['A%d' % i for i in range(8)]


def system(args):
    """The name of the system that a run started, from its command line. The
    first key that fits wins, so that the more special ones come first."""
    a = args.lower()
    for key, name in (('carthage', 'Carthage'), ('models-upgrade', 'Office 1.0 on a Lisa 2 (upgrade check)'),
                      ('models-macxl', 'MacWorks XL'), ('xenix', 'Xenix'), ('macworksplus', 'MacWorks Plus'),
                      ('macworks', 'MacWorks XL'), ('workshop', 'Workshop'), ('lisa1', 'Lisa 1 (Office 1.0)'),
                      ('twiggy', 'Lisa 1 (Office 1.0)'), ('card', 'Office System, Dual Parallel card')):
        if key in a:
            return name
    return 'Office System'


def ranges(addrs):
    """A list of addresses as text, with neighbours put together."""
    a = sorted(addrs); out = []; st = pr = a[0]
    for x in a[1:]:
        if x == pr + 1:
            pr = x; continue
        out.append((st, pr)); st = pr = x
    out.append((st, pr))
    return ', '.join('$%03X' % s if s == e else '$%03X-$%03X' % (s, e) for s, e in out)


def main(d):
    """Reads all logs of a directory, collects, and prints the report."""
    logs = sorted(glob.glob(os.path.join(d, '*.log')))
    # What is collected: the calls by entry, system and caller; the state of
    # the registers around them; the reads from the ROM; and the reads of low
    # memory.
    entries = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    conv = collections.defaultdict(lambda: {'n': 0, 'carry': collections.Counter(),
                                             'changed': collections.Counter(), 'in': collections.defaultdict(set)})
    romreads = collections.defaultdict(lambda: collections.defaultdict(set))
    low = collections.defaultdict(lambda: collections.defaultdict(set))
    resumes = collections.defaultdict(collections.Counter)
    lowval = collections.defaultdict(collections.Counter)
    for f in logs:
        sysname = system(open(f + '.args').read())
        pend = None
        for line in open(f, errors='replace'):
            p = line.split()
            if not p or p[0].startswith('#'):
                continue
            # A jump into the ROM. When the call goes through its table,
            # remember it until the return.
            if p[0] == 'ENTER':
                if pend and not p[3].startswith('table'):
                    # back into the ROM while a call is still open: an RTE
                    # from an interrupt the caller's handler took in it
                    resumes[pend[0]][sysname] += 1
                    continue
                kind = p[3] if p[3].startswith('table') else 'direct $' + p[2]
                if 'exception' in p:
                    kind += ' (exception %s)' % p[p.index('exception') + 1]
                entries[kind][sysname][p[p.index('from') + 1]] += 1
                pend = (kind, int(p[p.index('ret') + 1], 16), p[p.index('regs') + 1:]) if kind.startswith('table') else None
            # The return that belongs to it: compare the registers.
            elif p[0] == 'LEAVE' and pend and int(p[2], 16) == pend[1] & 0xFFFFFF:
                kind, _, rin = pend
                rout = p[p.index('regs') + 1:]
                c = conv[kind]; c['n'] += 1
                c['carry'][int(rout[16], 16) & 1] += 1
                for i, n in enumerate(NAMES):
                    if n != 'A7' and rin[i] != rout[i]:
                        c['changed'][n] += 1
                    c['in'][n].add(rin[i])
                pend = None
            # A read from the ROM or the serial number by code outside.
            elif p[0] == 'READ':
                a = int(p[3], 16)
                key = 'serial number ($FE8000-$FEBFFF)' if (a & 0xFFC000) == 0xFE8000 else '$%06X (%d bytes)' % (a, int(p[4]))
                romreads[key][sysname].add('%s=%s' % (p[2], p[5]))
            # A read of low memory that only the ROM had written.
            elif p[0] == 'LOWREAD':
                low[sysname][p[2]].add(int(p[3], 16))
                lowval[int(p[3], 16)][p[4]] += 1
    # The report.
    print('# ROM census: %d lisarun runs' % len(logs))
    print('\n## Calls into the boot ROM (entry, system, callers:count)')
    for k in sorted(entries):
        for s in sorted(entries[k]):
            c = entries[k][s]
            print('%-28s %-34s %s' % (k, s, ' '.join('%s:%d' % x for x in c.most_common(8))))
    if resumes:
        print('\n## Returns into a ROM call after an interrupt taken inside it (entry, system: count)')
        for k in sorted(resumes):
            print('%-28s %s' % (k, ' '.join('%s: %d' % x for x in sorted(resumes[k].items()))))
    print('\n## Jump-table calling conventions observed (returns matched to their call)')
    for k in sorted(conv):
        c = conv[k]
        print('%s: %d returns, carry %s; registers changed: %s' % (
            k, c['n'], dict(c['carry']), ' '.join('%s(%d)' % (n, c['changed'][n]) for n in NAMES if c['changed'][n]) or 'none but A7'))
        # A register that had the same value in every call.
        fixed = ['%s=%s' % (n, next(iter(c['in'][n]))) for n in NAMES if len(c['in'][n]) == 1]
        if fixed:
            print('   always on entry: ' + ' '.join(fixed))
    print('\n## ROM and serial-number reads by code outside the ROM (pc=value)')
    for k in sorted(romreads):
        for s in sorted(romreads[k]):
            print('%-32s %-34s %s' % (k, s, ' '.join(sorted(romreads[k][s])[:10])))
    print('\n## Low memory read after the hand-off before any write from outside the ROM')
    for s in sorted(low):
        print('### ' + s)
        for pc, ad in sorted(low[s].items(), key=lambda kv: min(kv[1])):
            print('  pc %s: %s' % (pc, ranges(ad)))
    print('\n## Values of those bytes (address: value x count)')
    for a in sorted(lowval):
        print('  $%03X: %s' % (a, ' '.join('%s x%d' % kv for kv in lowval[a].most_common(4))))


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'build/romtrace')
