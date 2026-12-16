| cardprobe.s - a test boot block that records the state a slot 1 Dual
| Parallel Port card's VIAs are left in at the hand-off: registers 2, 3,
| 11, 12 and 14 (DDRB, DDRA, ACR, PCR, IER) and 15 (port A, no handshake)
| of the VIA at $FC2001 then of the one at $FC2801 (registers 8 bytes
| apart), as bytes at $1000. Plus the boot ROM's own registers D0-D7/A0-A7
| are not needed. Then it stops in a loop. Black-box: it only reads
| hardware registers, to learn what a replacement card ROM must leave.
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
        .text
start:  movea.l #0xFC2001,%a0
        lea     0x1000.w,%a1
        bsr.s   one
        movea.l #0xFC2801,%a0
        bsr.s   one
        move.w  #0x600D,0x1020.w
1:      bra.s   1b
one:    move.b  16(%a0),(%a1)+
        move.b  24(%a0),(%a1)+
        move.b  88(%a0),(%a1)+
        move.b  96(%a0),(%a1)+
        move.b  112(%a0),(%a1)+
        move.b  120(%a0),(%a1)+
        move.b  0(%a0),(%a1)+
        addq.l  #1,%a1
        rts
