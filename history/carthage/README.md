# Carthage, a Unix in Pascal for the Lisa (history)

Carthage was our own small Unix for the Lisa, written entirely in Free
Pascal with a little 68000 assembly: a swapping kernel for the 68000 and the
Lisa's segment MMU, a Berkeley-style file system, a run-time library, a
shell and 42 commands. Version 0.1 (14 December 2026) started multi-user on
the Lisa 2/5, the Lisa 2/10 and the Macintosh XL.

It was taken out of the emulator on 28 December 2026, because it was too
complicated to be sure that it is right. It is kept here as a record. It is
not built, tested or maintained, and is not on the roadmap.

| Here | What |
|---|---|
| `carthage/` | the sources: boot block, kernel (`sys`), run-time library (`rtl`), library units, commands, `/etc`, and `mkroot`, which makes the disk |
| `docs/carthage.md` | the design note |
| `scripts/` | its build, install, check and serial login scripts |
| `emulator-side.patch` | what `lisarun --install carthage` and `screen-text.py --carthage` were |

The worklog, with screenshots, is
[docs/worklog/2026-12-14-carthage.md](../../docs/worklog/2026-12-14-carthage.md).

The files are as they were, so paths in them are those of the old layout
and the scripts do not run from here. To build and run it, check out the last
commit that had it in place:

    git checkout 1cd62e9
    make carthage-tools
    scripts/carthage.sh install
    scripts/carthage.sh start

`carthage/rtl` has files of Free Pascal's run-time library, under its own
licence (`carthage/rtl/COPYING.FPC`); see
[ACKNOWLEDGEMENTS.md](../../ACKNOWLEDGEMENTS.md).
