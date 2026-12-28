"""scripts/lisaem-diff.py on small made-up traces: a polling loop that goes
round a different number of times resynchronises, a context difference is
counted with --mmu-context, a long detour on LisaEm's side is stepped over
with --anchor-skip, and --sync-pc starts both at a PC."""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, 'scripts', 'lisaem-diff.py')


def run(tmp_path, lisaem, lisarun, *args):
    """Writes both traces, compares them with the script and gives its output.
    Lines of LisaEm hold the context and the PC, those of lisarun the PC and
    more."""
    le = tmp_path / 'lisaem.txt'
    lr = tmp_path / 'lisarun.pc'
    le.write_text('# LisaEm CPU trace\n' + ''.join('%d/%08x (\n' % (c, p) for c, p in lisaem))
    lr.write_text(''.join(line + '\n' for line in lisarun))
    out = subprocess.run([sys.executable, SCRIPT, str(le), str(lr), '--print', '0'] + list(args),
                         capture_output=True, text=True, check=True).stdout
    return out


def body(n0):
    """The addresses of n0 instructions of two bytes each, in a row."""
    return list(range(0x1000, 0x1000 + 2 * n0, 2))


def test_loop_count_resynchronises(tmp_path):
    head = body(20)
    # The same loop, 5 times round in one trace and 8 times in the other.
    loop_le = [0x2000, 0x2002] * 5
    loop_lr = [0x2000, 0x2002] * 8
    tail = body(30)[::-1]
    le = [(1, p) for p in head + loop_le + tail]
    lr = ['%06X' % p for p in head + loop_lr + tail]
    out = run(tmp_path, le, lr)
    assert 'matched %d instructions; 1 divergences' % (len(head) + len(loop_le) + len(tail)) in out
    assert '1 divergences resynchronised within 64' in out


def test_context_difference(tmp_path):
    pcs = body(30)
    le = [(1, p) for p in pcs[:10]] + [(2, p) for p in pcs[10:12]] + [(1, p) for p in pcs[12:]]
    # lisarun's file with --mmu-context: PC SR CTX SETUP; supervisor is LisaEm's 1
    lr = ['%06X 2700 0 0' % p for p in pcs[:10]] + ['%06X 0000 1 0' % p for p in pcs[10:12]] \
        + ['%06X 2700 0 0' % p for p in pcs[12:]]
    out = run(tmp_path, le, lr, '--mmu-context')
    assert 'matched 30 instructions; 0 divergences' in out
    # Now a different context at one step, which must be found.
    lr[10] = '%06X 0000 2 0' % pcs[10]
    out = run(tmp_path, le, lr, '--mmu-context')
    assert '1 divergences at the same PC in a different MMU context' in out


def test_anchor_skip_and_sync_pc(tmp_path):
    head = body(20)
    # A long way round on one side only: 9000 instructions.
    detour = [0x3000, 0x3002, 0x3004] * 3000
    after = list(range(0x4000, 0x4000 + 2 * 6000, 2))
    le = [(1, p) for p in head + detour + after]
    lr = ['%06X' % p for p in head + after]
    # The normal search does not reach that far.
    out = run(tmp_path, le, lr, '--resync', '100', '--resync-max', '800')
    assert 'no resynchronisation' in out
    # An anchor further on in the other trace does.
    out = run(tmp_path, le, lr, '--resync', '100', '--resync-max', '800', '--anchor-skip', '50')
    assert 'jumped: LisaEm %d instructions, lisarun 50 steps' % (len(detour) + 50) in out
    # Or both are started at the same address.
    out = run(tmp_path, le, lr, '--sync-pc', '4000')
    assert 'synchronised at 004000: skipped LisaEm %d instructions, lisarun %d steps' \
        % (len(head) + len(detour), len(head)) in out
    assert 'matched %d instructions; 0 divergences' % len(after) in out
