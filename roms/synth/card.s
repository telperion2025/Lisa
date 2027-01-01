| card.s - the replacement ID ROM of the Dual Parallel Port card
| (docs/synthetic-roms.md section 8, docs/synthetic-roms-spec.md section 8).
| Independently written; implementation session; sources: the spec's
| section 8 (what software reads from the card: the id $E002 in the first
| two bytes, nothing else) and a black-box probe of the VIA state at the
| hand-off (tests/synth-rom/cardprobe.s).
|
| The ROM's bytes sit on the odd addresses of the card's window, so ROM
| byte k is at slot base + 2k + 1. Layout (between our two ROMs, so ours):
|   bytes 0-1  the card id, $E002
|   bytes 2-3  the length in bytes of the start-up code
|   bytes 4-   the start-up code: the boot ROM copies it to RAM and calls
|              it with D1 the id and A1 the slot base + 1; it returns
|              with RTS and may change D0-D2/A0-A1 only.
| The start-up code puts both of the card's VIAs (at base + $2000 and
| base + $2800, registers 8 bytes apart) in the state the OS driver
| expects: no interrupts enabled or pending, both ports inputs, the
| auxiliary and peripheral control registers clear.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
        .text
        .byte   0xE0, 0x02
        .word   code_end - code
code:   lea     0x2000(%a1),%a0
        bsr.s   quiet
        lea     0x2800(%a1),%a0
quiet:  move.b  #0x7F,112(%a0)          | IER: every interrupt off
        move.b  #0x7F,104(%a0)          | IFR: every flag clear
        clr.b   16(%a0)                 | DDRB: inputs
        clr.b   24(%a0)                 | DDRA: inputs
        clr.b   88(%a0)                 | ACR
        clr.b   96(%a0)                 | PCR
        rts
code_end:
