| probe.s - the boot ROM entry-point probe (stage 0b of docs/synthetic-roms.md:
| T1, T2, T4; then test S3 of section 8.2 on the replacement). Built and run
| by scripts/rom-probe.sh, which also checks the results against
| docs/synthetic-roms-spec.md section 3.
|
| Block 0 (the boot block) reads blocks 1-3 to $20200 through $FE0090 and
| jumps there. Each probe call starts from the same register values
| (SENTINELS, then the call's arguments), and after it the probe stores all
| 16 registers and SR: 68 bytes a call, from $1000, ended by 'PROB'.
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
        .equ    RESPTR, 0x0EF8          | where the next result goes
        .equ    SRSAVE, 0x0EFE
        .equ    REGSAVE, 0x0F00         | 16 longs
        .equ    HDR, 0x3F00             | header buffer for block reads
        .equ    BUF, 0x4000             | data buffer for block 10
        .equ    HDBUFV, 0x0EF0          | the data buffer hdread uses
        .equ    CKD1, 0x0EEC            | D1 for cksum
        .text
        .globl _start
_start:
| --- block 0: load blocks 1-3 (the rest of the probe) to $20200
        move.w  #0x2700,%sr
        movea.l #0x7F000,%sp
        moveq   #1,%d1
        movea.l #0x20200,%a2
1:      movea.l #0x1FF00,%a1
        move.l  #0x1200000,%d2
        moveq   #10,%d3
        moveq   #3,%d4
        movem.l %d1/%a2,-(%sp)
        jsr     0xFE0090
        movem.l (%sp)+,%d1/%a2
        bcs.s   9f
        lea     512(%a2),%a2
        addq.l  #1,%d1
        cmpi.l  #4,%d1
        bne.s   1b
        jmp     stage1
9:      move.l  #0x4C4F4144,0x1000      | 'LOAD': the loader failed
8:      bra.s   8b
        .org    0x200
stage1:
        move.l  #0x1000,RESPTR
| --- $90, hard-disk reads
        move.l  #BUF,HDBUFV
        moveq   #10,%d1                 | block 10: a known pattern
        bsr     hdread
        move.l  #0x6000,HDBUFV          | past-end reads go elsewhere
        move.l  #9728,%d1               | past the end of a 9728-block disk
        bsr     hdread
        move.l  #0xFFFFFF,%d1
        bsr     hdread
| --- $94, floppy reads (after a hard-disk start-up)
        move.l  #0x80000000,%d1         | drive $80, side 0, sector 0, track 0
        bsr     fdread
        move.l  #0x80001E00,%d1         | sector 30: no such sector
        bsr     fdread
        move.l  #0x8000005A,%d1         | track 90: no such track
        bsr     fdread
        move.l  #0x00000000,%d1         | drive 0: none on a Lisa 2
        bsr     fdread
| --- $BC, checksums. D1's low word chooses the layout: 0, words next to
| each other (blocks in RAM, as the OS calls it); not 0, words a byte apart
| (high byte at A0, low at A0+2, next word at A0+4), as parameter memory
| sits on the odd bytes of the floppy controller's RAM. The probe writes
| the byte-apart words with MOVEP, with $5A in the bytes between.
        clr.l   CKD1                    | eight patterns, words next to each other
        lea     pats(%pc),%a5
        moveq   #7,%d7
2:      bsr     fill5a
        move.l  (%a5)+,(%a0)+
        move.l  (%a5)+,(%a0)+
        movem.l %d7/%a5,-(%sp)
        moveq   #3,%d0
        bsr     cksum
        movem.l (%sp)+,%d7/%a5
        dbra    %d7,2b
        move.l  #1,CKD1                 | the same, a byte apart
        lea     pats(%pc),%a5
        moveq   #7,%d7
6:      bsr     fill5a
        move.l  (%a5)+,%d0
        movep.l %d0,0(%a0)
        move.l  (%a5)+,%d0
        movep.l %d0,8(%a0)
        movem.l %d7/%a5,-(%sp)
        moveq   #3,%d0
        bsr     cksum
        movem.l (%sp)+,%d7/%a5
        dbra    %d7,6b
        bsr     fill5a                  | one word, a byte apart
        move.w  #0x1234,%d0
        movep.w %d0,0(%a0)
        moveq   #0,%d0
        bsr     cksum
        bsr     fill5a                  | from an odd address, as parameter memory
        move.l  #0x12345678,%d0
        movep.l %d0,1(%a0)
        bsr     sentinels
        movea.l #0x2001,%a0
        moveq   #1,%d0
        moveq   #1,%d1
        jsr     0xFE00BC
        bsr     store
        bsr     sentinels               | block 10: 256 words next to each other
        movea.l #BUF,%a0
        move.l  #0xD000FF,%d0           | the high word is the caller's
        move.l  #0xD1D10000,%d1
        jsr     0xFE00BC
        bsr     store
        bsr     sentinels               | block 10: 128 words a byte apart
        movea.l #BUF,%a0
        move.l  #0xD0007F,%d0
        jsr     0xFE00BC
        bsr     store
| --- $88, display a message
        bsr     sentinels
        lea     msg(%pc),%a3
        moveq   #0x12,%d5
        moveq   #0x16,%d6
        jsr     0xFE0088
        bsr     store
        bsr     sentinels
        lea     msg2(%pc),%a3
        moveq   #0x1A,%d5
        moveq   #0x16+7,%d6
        jsr     0xFE0088
        bsr     store
| --- $9C and $A0: plain returns
        bsr     sentinels
        jsr     0xFE009C
        bsr     store
        bsr     sentinels
        jsr     0xFE00A0
        bsr     store
        movea.l RESPTR,%a0
        move.l  #0x50524F42,(%a0)       | 'PROB': the end
3:      bra.s   3b

hdread: move.l  %d1,-(%sp)
        bsr     sentinels
        move.l  (%sp)+,%d1
        movea.l HDBUFV,%a2
        lea     -0x100(%a2),%a1
        move.l  #0x1200000,%d2
        move.l  #0x5A5A000A,%d3         | the caller's high word, 10 retries
        moveq   #3,%d4
        jsr     0xFE0090
        bra.s   store
fdread: move.l  %d1,-(%sp)
        bsr     sentinels
        move.l  (%sp)+,%d1
        move.l  %d1,%d7
        movea.l #0x1FF00,%a1
        movea.l #0x3000,%a2
        move.l  #0x300000,%d2
        movea.l #0xFCC001,%a0
        movea.l #0xFCDD81,%a3
        jsr     0xFE0094
        bra.s   store
cksum:  move.w  %d0,-(%sp)
        bsr     sentinels
        move.w  (%sp)+,%d0
        move.l  CKD1,%d1
        movea.l #0x2000,%a0
        jsr     0xFE00BC
| store: every register and SR to the next result
store:  move.w  %sr,SRSAVE
        movem.l %d0-%d7/%a0-%a7,REGSAVE
        movea.l RESPTR,%a0
        lea     REGSAVE,%a1
        moveq   #15,%d0
4:      move.l  (%a1)+,(%a0)+
        dbra    %d0,4b
        move.w  SRSAVE,(%a0)+
        clr.w   (%a0)+
        move.l  %a0,RESPTR
        rts
| sentinels: every register but A7 to a value of its own ($D0D0D0D0 ...)
sentinels:
        movem.l sent(%pc),%d0-%d7/%a0-%a6
        rts
| fill5a: $2000-$200F to $5A, A0 = $2000
fill5a: movea.l #0x2000,%a0
        moveq   #3,%d0
5:      move.l  #0x5A5A5A5A,(%a0)+
        dbra    %d0,5b
        movea.l #0x2000,%a0
        rts
        .align  2
sent:   .long   0xD0D0D0D0,0xD1D1D1D1,0xD2D2D2D2,0xD3D3D3D3
        .long   0xD4D4D4D4,0xD5D5D5D5,0xD6D6D6D6,0xD7D7D7D7
        .long   0xA0A0A0A0,0xA1A1A1A1,0xA2A2A2A2,0xA3A3A3A3
        .long   0xA4A4A4A4,0xA5A5A5A5,0xA6A6A6A6
pats:   .long   0x00000000,0x00000000
        .long   0x00010000,0x00000000
        .long   0x00000001,0x00000000
        .long   0x00000000,0x00000001
        .long   0x80000000,0x00000000
        .long   0x00008000,0x00000000
        .long   0x12345678,0x9ABCDEF0
        .long   0xFFFFFFFF,0xFFFFFFFF
msg:    .asciz  "PROBE 1"
msg2:   .asciz  "...."
        .align  2
