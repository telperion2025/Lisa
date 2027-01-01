| monitor.s - a test boot block: maps logical segment 2 onto physical
| $120000 (free RAM), puts a message there, sets segment 0 invalid and calls $FE0084
| (monitor) with A3 the message; the ROM must show it and its menu.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
        .text
| Copy the second part to $24000. It turns on setup mode, in which this place
| cannot be reached.
start:  lea     stub(%pc),%a0
        lea     0x24000,%a1
        moveq   #63,%d0                 | 64 words
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     0x24000                 | go on in the copy
        | segment 2 (logical $40000) onto physical $120000, a message there,
        | segment 0 invalid, then $FE0084
stub:   move.w  #0x2700,%sr             | no interrupts
        tst.b   0xFCE010                | setup mode on
        move.w  #0x0900,0x40008         | segment 2 begins at physical $120000
        tst.b   0xFCE012                | setup mode off
        lea     0x40100,%a0             | where the message goes
        lea     msg(%pc),%a1            | copy it with its zero
1:      move.b  (%a1)+,(%a0)+
        bne.s   1b
        tst.b   0xFCE010                | setup mode on
        move.w  #0x0C00,0x8000.l        | segment 0: access not allowed
        tst.b   0xFCE012                | setup mode off
        lea     0x40100,%a3             | A3: the message
        jmp     0xFE0084                | ROM: monitor
msg:    .asciz  "Remapped message 42"
