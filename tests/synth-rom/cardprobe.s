| cardprobe.s - a test boot block that records the state a slot 1 Dual
| Parallel Port card's VIAs are left in at the hand-off: registers 2, 3,
| 11, 12 and 14 (DDRB, DDRA, ACR, PCR, IER) and 15 (port A, no handshake)
| of the VIA at $FC2001 then of the one at $FC2801 (registers 8 bytes
| apart), as bytes at $1000. Plus the boot ROM's own registers D0-D7/A0-A7
| are not needed. Then it stops in a loop. Black-box: it only reads
| hardware registers, to learn what a replacement card ROM must leave.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
        .text
start:  movea.l #0xFC2001,%a0           | first VIA
        lea     0x1000.w,%a1            | results
        bsr.s   one
        movea.l #0xFC2801,%a0           | second VIA; A1 goes on
        bsr.s   one
        move.w  #0x600D,0x1020.w        | mark: finished
1:      bra.s   1b                      | stop here
| One VIA: register n is at 8n. Reading some registers clears interrupt flags,
| which does not matter here.
one:    move.b  16(%a0),(%a1)+          | 2: DDRB
        move.b  24(%a0),(%a1)+          | 3: DDRA
        move.b  88(%a0),(%a1)+          | 11: ACR
        move.b  96(%a0),(%a1)+          | 12: PCR
        move.b  112(%a0),(%a1)+         | 14: IER
        move.b  120(%a0),(%a1)+         | 15: port A, no handshake
        move.b  0(%a0),(%a1)+           | 0: port B
        addq.l  #1,%a1                  | one byte free: 8 for each VIA
        rts
