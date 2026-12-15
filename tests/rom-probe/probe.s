| probe.s - the boot ROM probe (stage 0b of docs/synthetic-roms.md: T1, T2, T4).
| Built and run by scripts/rom-probe.sh. Copyright (c) 2026 telperion2025. MIT licence.
        .text
        .globl _start
_start:
        move.w  #0x2700,%sr
        movea.l #0x1000,%a6             | results
        movea.l #0x7F000,%sp
| --- $90 hard-disk reads: good block, past the end, far past the end
        moveq   #1,%d1
        bsr     pread
        move.l  #9728,%d1
        bsr     pread
        move.l  #0xFFFFFF,%d1
        bsr     pread
| --- $94 floppy reads: D1 = drive<<24 | side<<16 | sector<<8 | track
        move.l  #0x80000000,%d1         | sector 0 track 0
        bsr     fread
        move.l  #0x80001E00,%d1         | sector 30 track 0 (no such sector)
        bsr     fread
        move.l  #0x8000005A,%d1         | track 90
        bsr     fread
        move.l  #0x00000000,%d1         | drive 0 (none on a Lisa 2)
        bsr     fread
| --- $BC checksums over 4 words at $2000
        lea     pats(%pc),%a5
        moveq   #NPATS-1,%d7
1:      movea.l #0x2000,%a0
        move.l  (%a5)+,(%a0)+
        move.l  (%a5)+,(%a0)+
        movea.l #0x2000,%a0
        move.l  #0x00000003,%d0
        moveq   #0,%d2
        moveq   #0,%d3
        movem.l %d7/%a5/%a6,-(%sp)
        jsr     0xFE00BC
        movem.l (%sp)+,%d7/%a5/%a6      | flags unchanged by MOVEM
        bsr     store
        dbra    %d7,1b
        move.l  #0x50524F42,(%a6)+      | 'PROB' end mark
2:      bra.s   2b

pread:  movea.l #0x1FF00,%a1
        movea.l #0x3000,%a2
        move.l  #0x1200000,%d2
        moveq   #10,%d3
        moveq   #3,%d4
        moveq   #0,%d0
        move.l  %a6,-(%sp)
        jsr     0xFE0090
        movea.l (%sp)+,%a6
        bra.s   store
fread:  movea.l #0x1FF00,%a1
        movea.l #0x3000,%a2
        move.l  #0x300000,%d2
        move.l  %d1,%d7
        movea.l #0xFCC001,%a0
        movea.l #0xFCDD81,%a3
        moveq   #0,%d0
        move.l  %a6,-(%sp)
        jsr     0xFE0094
        movea.l (%sp)+,%a6
store:  move.w  %sr,-(%sp)
        move.l  %d0,(%a6)+
        move.l  %d2,(%a6)+
        move.l  %d3,(%a6)+
        move.l  %a0,(%a6)+
        move.w  (%sp)+,%d6
        move.l  %d6,(%a6)+              | low word: SR
        rts
pats:   .long 0x00000000,0x00000000
        .long 0x00010000,0x00000000
        .long 0x00000001,0x00000000
        .long 0x00000000,0x00000001
        .long 0x80000000,0x00000000
        .long 0x00008000,0x00000000
        .long 0x12345678,0x9ABCDEF0
        .long 0xFFFFFFFF,0xFFFFFFFF
        .equ NPATS, 8
