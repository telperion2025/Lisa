#!/usr/bin/env python3
"""desktop-latency.py - how quickly the Office System desktop answers the
mouse in lisarun (roadmap step 597, the desktop interactivity budget).

    scripts/desktop-latency.py [HD]        (default build/apps-hd.img)

Starts the Office System from a copy of a ProFile made by
scripts/install-office-apps.sh (Lisa 2/5, --fixed-clock) and, once the
desktop is up, times three things the person does all the time:

  menu     the button goes down on File/Print: the menu is drawn
  icon     a click on the Calculator icon in the hard disk's window
           (open at start-up): the icon is shown selected
  window   a double click on the Clock: its window is open and drawn

For each, the screen is saved every 20,000 steps after the action
(200,000 for the window), and
it reports the first screen that differs (the Lisa has answered) and the
last one that does (the screen has settled; the Clock's window never
settles, its seconds tick). It is reported in steps, in
Lisa time (E clocks from the run, 2 us each) and in host time at this
run's speed. The budget is that the host answers (first change) within 100 ms (a
person sees anything slower as lag) and never slower than a real Lisa.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LISARUN = os.path.join(ROOT, 'build', 'lisarun')
DESKTOP = 45000000                      # steps after which the desktop is up

# name, the pointer move then the action, what undoes it, the steps
# between screens and how many screens
ACTIONS = [
    ('menu', ['mouseto 100 8', 'button down'], ['button up', 'mouseto 0 0'], 20000, 150),
    ('icon', ['mouseto 190 205', 'click'], [], 20000, 150),
    ('window', ['mouseto 70 205', 'click', '+200000 click'], [], 200000, 150),
]


def main():
    """Writes one input script with all the actions and many screens, runs it,
    and compares the screens."""
    hd_src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'build', 'apps-hd.img')
    if not os.path.exists(hd_src):
        sys.exit('no %s: run scripts/install-office-apps.sh first' % hd_src)
    work = tempfile.mkdtemp()
    # Work with a copy, because the Office System writes to its disk.
    try:
        hd = os.path.join(work, 'hd.img')
        shutil.copyfile(hd_src, hd)
        lines, marks = [], []
        step = DESKTOP
        # Put every action on the time line: the pointer to a neutral place, a
        # pause, the action, the screens, and what undoes the action.
        for name, act, after, gap, nshots in ACTIONS:
            lines.append('%d mouseto 0 0' % step)
            step += 5000000                      # settle before acting
            # the pointer is moved first; the action starts at 'start'
            lines.append('%d %s' % (step, act[0]))
            step += 2000000
            start = step
            for a in act[1:]:
                # "+N action" comes N steps after the start.
                m = re.match(r'\+(\d+) (.*)', a)
                if m:
                    lines.append('%d %s' % (start + int(m.group(1)), m.group(2)))
                else:
                    lines.append('%d %s' % (start, a))
            shots = []
            # The first screen is taken just before the action, to compare
            # with.
            for k in range(nshots + 1):
                p = os.path.join(work, '%s-%03d.pbm' % (name, k))
                lines.append('%d screen %s' % (start + k * gap - 1, p))
                shots.append(p)
            step = start + nshots * gap + 10
            for a in after:
                lines.append('%d %s' % (step, a))
            step += 20000000
            marks.append((name, start, shots, gap))
        # Run everything at once.
        inp = os.path.join(work, 'in.txt')
        lines.sort(key=lambda l: int(l.split()[0]))     # stable: file order kept
        open(inp, 'w').write('\n'.join(lines) + '\n')
        r = subprocess.run([LISARUN, '--model', '2/5', '--disk', '', '--no-forcing',
                            '--fixed-clock', '--hd', hd, '--input', inp,
                            '--steps', str(step)], capture_output=True, text=True, cwd=ROOT)
        out = r.stderr + r.stdout
        # How long it took, on this computer and in Lisa time. An E clock
        # lasts 2 microseconds.
        m = re.search(r'(\d+) steps in (\d+) ms', out)
        e = re.search(r'emulated time [\d.]+ s \((\d+) E clocks\)', out)
        if not (m and e):
            sys.exit('lisarun failed:\n' + out[-2000:])
        steps, ms, eclk = int(m.group(1)), int(m.group(2)), int(e.group(1))
        us_per_step_lisa = eclk * 2.0 / steps
        us_per_step_host = ms * 1000.0 / steps
        print('desktop latency, Office System on a Lisa 2/5 (%d steps, %.1f us of Lisa time and %.3f us of host time a step)'
              % (steps, us_per_step_lisa, us_per_step_host))
        worst = 0.0
        # For each action: which screens differ from the one before?
        for name, start, shots, gap in marks:
            data = [open(p, 'rb').read() for p in shots]
            changes = [k for k in range(1, len(data)) if data[k] != data[k - 1]]
            if not changes:
                print('%-7s no change on the screen' % name)
                continue

            def ms(k):
                """The time from the action to screen k in milliseconds, on a
                Lisa and on this computer."""
                return k * gap * us_per_step_lisa / 1000, k * gap * us_per_step_host / 1000

            first = ms(changes[0])
            worst = max(worst, first[1])
            line = '%-7s answers within %8d steps (%5.0f ms on a Lisa, %6.1f ms on this host)' % (
                name, changes[0] * gap, first[0], first[1])
            # No change in the last ten screens means that the picture has
            # settled.
            if changes[-1] < len(data) - 10:
                done = ms(changes[-1])
                line += '; done within %d steps (%.0f ms, %.1f ms)' % (changes[-1] * gap, done[0], done[1])
            else:
                line += '; still changing (a clock)'
            print(line)
        print('budget (100 ms on the host): %s' % ('met' if worst <= 100 else 'NOT met'))
    finally:
        if os.environ.get('KEEP'):
            print('screens kept in', work)
        else:
            shutil.rmtree(work)


if __name__ == '__main__':
    main()
