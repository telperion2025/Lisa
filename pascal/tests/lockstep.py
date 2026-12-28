"""Run the Python and Free Pascal boots side by side and report where they part.

    python3 pascal/tests/lockstep.py [--steps N] [--context K]

Both emulators print one trace line per step (see
lisa_emu/tools/lockstep_trace.py and pascal/src/machine.pas); the lines are
compared as they arrive through pipes, so no trace files are written.
"""
from __future__ import annotations

import argparse
import collections
import os
import subprocess
import sys

# The names of a trace line's fields, for the report.
FIELDS = (["pc", "op"] + [f"d{i}" for i in range(8)] + [f"a{i}" for i in range(8)]
          + ["sr", "ctx", "setup"])


def main() -> int:
    """Start both emulators, compare their lines, and report the first that
    differs. Returns 1 if the traces part."""
    ap = argparse.ArgumentParser()
    ap.add_argument("--steps", type=int, default=8_000_000)
    ap.add_argument("--context", type=int, default=8, help="lines shown before the difference")
    ap.add_argument("--lisarun", default="build/lisarun")
    args = ap.parse_args()

    env = dict(os.environ, PYTHONPATH=".")
    py = subprocess.Popen([sys.executable, "-m", "lisa_emu.tools.lockstep_trace", "--steps", str(args.steps)],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, text=True, bufsize=1 << 20)
    pas = subprocess.Popen([args.lisarun, "--trace", "--no-fdc", "--steps", str(args.steps)],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1 << 20)
    # The last lines that agreed, to show how the difference came about.
    recent: collections.deque[str] = collections.deque(maxlen=args.context)
    n = 0
    result = 0
    try:
        while True:
            lp = py.stdout.readline()
            lq = pas.stdout.readline()
            if not lp and not lq:
                print(f"traces identical for {n} lines")
                break
            if lp != lq:
                print(f"first difference at trace line {n}")
                for r in recent:
                    print(f"   {r}")
                print(f"py {lp.rstrip() or '<end of trace>'}")
                print(f"fp {lq.rstrip() or '<end of trace>'}")
                if lp and lq:
                    # Name the registers that differ.
                    diffs = [f"{name}: py {x} fp {y}" for name, x, y in zip(FIELDS, lp.split(), lq.split()) if x != y]
                    print("differs in " + "; ".join(diffs))
                result = 1
                break
            recent.append(lp.rstrip())
            n += 1
            if n % 500_000 == 0:
                print(f"... {n} lines match", flush=True)
    # Stop both, and pass on what they had to say.
    finally:
        for p in (py, pas):
            p.stdout.close()
            p.kill()
            p.wait()
        for name, p in (("python", py), ("pascal", pas)):
            err = p.stderr.read().strip()
            if err:
                print(f"[{name}] {err}")
    return result


if __name__ == "__main__":
    raise SystemExit(main())
