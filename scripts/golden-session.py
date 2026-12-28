#!/usr/bin/env python3
"""golden-session.py - record and check golden sessions (roadmap steps 794, 430).

A golden session is a run of lisarun that must always end up the same: the
machine, the disks, the keyboard and mouse input, and the screens it shows
at named checkpoints. It is one text file (tests/golden/*.session):

    # comment
    title   Office System desktop on a Lisa 2/5
    args    --model 2/5 --no-forcing --disk ''       lisarun options
    hd      build/apps-hd.img                         copied, then --hd COPY
                                                      (hd blank: a new, empty drive)
    disk    $TOSEC_OFFICE1                            a floppy, copied, --disk COPY
    insert  $MACWORKS/install.dc42                    a disk for the input to put
                                                      in later, copied: the input
                                                      names it $INSERT0, $INSERT1...
    needs   build/apps-hd.img                         skip the session without it
    steps   60000000                                  --steps
    input                                             the input script follows,
    25000000 screen desktop                           lisarun's inputscript format;
    +2000000 click                                    "screen NAME" names a checkpoint
    end
    expect  desktop 1a2b...                           SHA-256 of that checkpoint's PBM

record keeps each checkpoint's screen beside the session as NAME-CP.pbm, so
a failed check can show which dots changed.

Paths are relative to the repository; $NAME is taken from the environment.
--fixed-clock is always added, so a session does not depend on the date.

    scripts/golden-session.py check FILE...    run each session; any screen
                                               that differs is reported with
                                               the number of dots changed and
                                               a picture (NAME-diff.png: the
                                               dots that differ in black)
    scripts/golden-session.py record FILE...   run and write the expect lines
    scripts/golden-session.py show FILE        print the lisarun command

Exit status: 0 all matched (or skipped), 1 a screen differed, 2 an error.
"""
import hashlib
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')


# One session file: what it says, and how to run it.
class Session:
    def __init__(self, path):
        """Reads the file. The words at the start of the lines are explained
        at the top of this script."""
        self.path = path
        self.name = os.path.splitext(os.path.basename(path))[0]
        self.title = self.name
        self.args = []
        self.hd = None
        self.disks = []
        self.inserts = []
        self.needs = []
        self.steps = None
        self.input = []
        self.expect = {}
        self.order = []
        in_input = False
        for raw in open(path):
            line = raw.rstrip('\n')
            # Everything between "input" and "end" is passed on, and the names
            # of the checkpoints are noted.
            if in_input:
                if line.strip() == 'end':
                    in_input = False
                    self.input.append('+1 end')
                    continue
                self.input.append(line)
                m = re.match(r'\s*\+?\d+\s+screen\s+(\S+)', line)
                if m:
                    self.order.append(m.group(1))
                continue
            # All other lines have a word and what belongs to it.
            s = line.strip()
            if not s or s.startswith('#'):
                continue
            key, _, rest = s.partition(' ')
            rest = rest.strip()
            if key == 'title':
                self.title = rest
            elif key == 'args':
                import shlex            # only needed for this line
                self.args += shlex.split(rest)
            elif key == 'hd':
                self.hd = expand(rest)
            elif key == 'disk':
                self.disks.append(expand(rest))
            elif key == 'insert':
                self.inserts.append(expand(rest))
            elif key == 'needs':
                self.needs.append(expand(rest))
            elif key == 'steps':
                self.steps = int(rest)
            elif key == 'input':
                in_input = True
            elif key == 'expect':
                cp, digest = rest.split()
                self.expect[cp] = digest
            else:
                raise SystemExit('%s: unknown line: %s' % (path, s))
        if self.steps is None:
            raise SystemExit('%s: no steps line' % path)

    def missing(self):
        """The files that the session needs and that are not there."""
        hd = [self.hd] if self.hd and self.hd != 'blank' else []
        return [p for p in self.needs + hd + self.disks + self.inserts
                if not os.path.exists(os.path.join(ROOT, p))]

    def command(self, work):
        """The command line of lisarun, with the copies in the directory
        work."""
        cmd = [LISARUN, '--fixed-clock'] + self.args + ['--steps', str(self.steps)]
        if self.hd:
            cmd += ['--hd', os.path.join(work, 'hd.img')]
        for i, d in enumerate(self.disks):
            cmd += ['--disk' if i == 0 else '--disk2', os.path.join(work, 'disk%d%s' % (i, os.path.splitext(d)[1]))]
        if self.input:
            cmd += ['--input', os.path.join(work, 'session.input')]
        return cmd

    def run(self, work):
        """Runs the session in WORK; returns {checkpoint: pbm path}."""
        # Copy the disks, because the run may write to them.
        if self.hd and self.hd != 'blank':
            shutil.copyfile(os.path.join(ROOT, self.hd), os.path.join(work, 'hd.img'))
        for i, d in enumerate(self.disks):
            shutil.copyfile(os.path.join(ROOT, d), os.path.join(work, 'disk%d%s' % (i, os.path.splitext(d)[1])))
        # The disks to put in later have names in the input script, which are
        # replaced by the paths of the copies.
        names = {}
        for i, d in enumerate(self.inserts):
            names['$INSERT%d' % i] = os.path.join(work, 'insert%d%s' % (i, os.path.splitext(d)[1]))
            shutil.copyfile(os.path.join(ROOT, d), names['$INSERT%d' % i])
        shots = {}
        lines = []
        for line in self.input:
            # Longer names first, so that $INSERT1 does not spoil $INSERT10.
            for k in sorted(names, reverse=True):
                line = line.replace(k, names[k])
            # Let each checkpoint write its screen into the work directory.
            m = re.match(r'(\s*\+?\d+\s+screen\s+)(\S+)(.*)', line)
            if m:
                shots[m.group(2)] = os.path.join(work, m.group(2) + '.pbm')
                line = m.group(1) + shots[m.group(2)] + m.group(3)
            lines.append(line)
        if lines:
            open(os.path.join(work, 'session.input'), 'w').write('\n'.join(lines) + '\n')
        # Run it. A checkpoint without a screen means that the run was too
        # short.
        r = subprocess.run(self.command(work), cwd=ROOT, capture_output=True, text=True)
        if r.returncode != 0:
            raise RuntimeError('lisarun failed (%d):\n%s' % (r.returncode, r.stderr[-2000:]))
        for cp, p in shots.items():
            if not os.path.exists(p):
                raise RuntimeError('checkpoint %s was not reached (the run ended first)' % cp)
        return shots


def expand(p):
    """Puts in environment variables."""
    return os.path.expandvars(p)


def sha(path):
    """The SHA-256 of a file."""
    return hashlib.sha256(open(path, 'rb').read()).hexdigest()


def read_pbm(path):
    """Reads a black and white picture in the binary PBM format: width, height
    and the dots."""
    data = open(path, 'rb').read()
    m = re.match(rb'P4\s+(\d+)\s+(\d+)\s', data)
    w, h = int(m.group(1)), int(m.group(2))
    return w, h, data[m.end():]


def diff_png(a, b, out):
    """Counts the dots that differ and draws them black on white in OUT."""
    wa, ha, da = read_pbm(a)
    wb, hb, db = read_pbm(b)
    if (wa, ha) != (wb, hb):
        return -1
    # Eight dots to a byte. Exclusive or leaves a 1 where the two differ.
    stride = (wa + 7) // 8
    rows = []
    count = 0
    for y in range(ha):
        ra = da[y * stride:(y + 1) * stride]
        rb = db[y * stride:(y + 1) * stride]
        x = bytes(p ^ q for p, q in zip(ra, rb))
        count += sum(bin(v).count('1') for v in x)
        # A row of a PNG starts with the number of its filter, and here black
        # is 0.
        rows.append(b'\0' + bytes(255 - v for v in x))
    def chunk(t, d):
        """A chunk of a PNG file: length, kind, data and checksum."""
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', wa, ha, 1, 0, 0, 0, 0)) +
           chunk(b'IDAT', zlib.compress(b''.join(rows))) + chunk(b'IEND', b''))
    open(out, 'wb').write(png)
    return count


def check(path, keep):
    """Runs a session and compares each checkpoint with the recording. Returns
    0, 1 or 2 like the script itself."""
    s = Session(path)
    miss = s.missing()
    if miss:
        print('skip  %s: needs %s' % (s.name, ', '.join(miss)))
        return 0
    if not s.expect:
        print('error %s: nothing recorded (run record first)' % s.name)
        return 2
    work = tempfile.mkdtemp(prefix='golden-')
    try:
        shots = s.run(work)
        bad = 0
        for cp in s.order:
            got = sha(shots[cp])
            want = s.expect.get(cp)
            if want is None:
                print('error %s: checkpoint %s has no expect line' % (s.name, cp))
                bad = max(bad, 2)
            elif got == want:
                print('ok    %s: %s' % (s.name, cp))
            # Keep the screen, and show where it differs when the recorded
            # picture is there.
            else:
                bad = max(bad, 1)
                out = os.path.join(keep, '%s-%s' % (s.name, cp))
                shutil.copyfile(shots[cp], out + '.pbm')
                print('FAIL  %s: %s differs from the recording (%s); this run\'s screen is %s.pbm'
                      % (s.name, cp, want[:12], out))
                ref = os.path.join(os.path.dirname(os.path.abspath(path)), '%s-%s.pbm' % (s.name, cp))
                if os.path.exists(ref):
                    n = diff_png(ref, out + '.pbm', out + '-diff.png')
                    print('      %d dots differ from %s (%s-diff.png)' % (n, ref, out))
        return bad
    finally:
        shutil.rmtree(work, ignore_errors=True)


def record(path, keep):
    """Runs a session and writes its expect lines again."""
    s = Session(path)
    miss = s.missing()
    if miss:
        print('skip  %s: needs %s' % (s.name, ', '.join(miss)))
        return 0
    work = tempfile.mkdtemp(prefix='golden-')
    try:
        shots = s.run(work)
        # Take the old lines and the empty ones at the end off first.
        lines = [l for l in open(path) if not l.startswith('expect ')]
        while lines and not lines[-1].strip():
            lines.pop()
        lines.append('\n')
        for cp in s.order:
            lines.append('expect %s %s\n' % (cp, sha(shots[cp])))
            # keep the picture beside the session, for diffs when a check fails
            shutil.copyfile(shots[cp], os.path.join(os.path.dirname(os.path.abspath(path)),
                                                    '%s-%s.pbm' % (s.name, cp)))
        open(path, 'w').write(''.join(lines))
        print('recorded %s: %s' % (s.name, ', '.join(s.order)))
        return 0
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main(argv):
    """The command line. The result is the worst that any session gave."""
    if len(argv) < 3 or argv[1] not in ('check', 'record', 'show'):
        print(__doc__)
        return 2
    keep = os.path.join(ROOT, 'build', 'golden')
    os.makedirs(keep, exist_ok=True)
    if argv[1] == 'show':
        print(' '.join(Session(argv[2]).command('WORK')))
        return 0
    worst = 0
    for p in argv[2:]:
        try:
            worst = max(worst, (check if argv[1] == 'check' else record)(p, keep))
        except RuntimeError as e:
            print('error %s: %s' % (p, e))
            worst = 2
    return worst


if __name__ == '__main__':
    sys.exit(main(sys.argv))
