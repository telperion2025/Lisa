| monitor.s - a test boot block: maps logical segment 2 onto physical
| $120000 (free RAM), puts a message there, sets segment 0 invalid and calls $FE0084
| (monitor) with A3 the message; the ROM must show it and its menu.
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
        .text
start:  lea     stub(%pc),%a0
        lea     0x24000,%a1
        moveq   #63,%d0
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     0x24000
        | segment 2 (logical $40000) onto physical $120000, a message there,
        | segment 0 invalid, then $FE0084
stub:   move.w  #0x2700,%sr
        tst.b   0xFCE010
        move.w  #0x0900,0x40008
        tst.b   0xFCE012
        lea     0x40100,%a0
        lea     msg(%pc),%a1
1:      move.b  (%a1)+,(%a0)+
        bne.s   1b
        tst.b   0xFCE010
        move.w  #0x0C00,0x8000.l
        tst.b   0xFCE012
        lea     0x40100,%a3
        jmp     0xFE0084
msg:    .asciz  "Remapped message 42"
