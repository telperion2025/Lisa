| trap.s - a boot block that takes an address error at once, for the
| replacement boot ROM's exception screen (scripts/synth-rom-check.sh).
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
        .text
start:  move.w  0x1001,%d0              | a word at an odd address
1:      bra.s   1b                   | only reached if the trap did not happen
