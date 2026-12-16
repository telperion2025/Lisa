| bootcheck.s - a test boot block for the replacement boot ROM's checks
| (scripts/synth-rom-check.sh). Started by the ROM at $20000 from a floppy
| or a hard disk, it checks the hand-off (D0 $AAAA, A2 $20000, SP $480,
| supervisor with interrupts masked), reads block 1 back through the ROM's
| own entry ($FE0094 for a floppy, $FE0090 for a hard disk, as the Lisa OS
| loader calls them), checks its pattern, prints the outcome with $FE0088
| and leaves a word at $1000: $600D good, $BAD0 + the step that failed.
| $1002 holds $1B3 (the device the ROM says it started from).
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
        .text
start:
        move.w  #0xBAD1,%d7
        cmp.l   #0xAAAA,%d0
        bne     fail
        move.w  #0xBAD2,%d7
        cmpa.l  #0x20000,%a2
        bne     fail
        move.w  #0xBAD3,%d7
        cmpa.l  #0x480,%sp
        bne     fail
        move.w  %sr,%d0
        and.w   #0x2700,%d0
        cmp.w   #0x2700,%d0
        bne     fail
        move.b  0x1B3.w,0x1003.w
        clr.b   0x1002.w
        | block 1: a floppy if A1 is the 12-byte tag buffer, else the hard disk
        move.w  #0xBAD4,%d7
        cmpa.l  #0x1FFF4,%a1
        bne.s   hd
        move.l  #0x80000100,%d1         | drive $80, side 0, sector 1, track 0
        tst.b   0x1B3.w
        bne.s   1f
        tst.b   0x2AF.w                 | a Lisa 1 started from its upper drive
        bne.s   1f
        moveq   #0,%d1
        move.w  #0x0100,%d1
1:      move.l  %d1,%d7
        movea.l #0x30000,%a1
        movea.l #0x30100,%a2
        movea.l #0xFCC001,%a0
        movea.l #0xFCDD81,%a3
        move.l  #0x300000,%d2
        jsr     0xFE0094
        move.w  #0xBAD5,%d7
        bcs.s   fail
        bra.s   check
hd:     moveq   #1,%d1
        movea.l #0x30000,%a1
        movea.l #0x30100,%a2
        move.l  #0x1200000,%d2
        moveq   #10,%d3
        moveq   #3,%d4
        jsr     0xFE0090
        move.w  #0xBAD6,%d7
        bcs.s   fail
check:  move.w  #0xBAD7,%d7
        movea.l #0x30100,%a2
        move.w  #255,%d1
        moveq   #0,%d0
2:      cmp.w   (%a2)+,%d0
        bne.s   fail
        addq.w  #1,%d0
        dbra    %d1,2b
        move.w  #0x600D,0x1000.w
        lea     okmsg(%pc),%a3
        bra.s   show
fail:   move.w  %d7,0x1000.w
        lea     badmsg(%pc),%a3
show:   moveq   #20,%d5
        moveq   #4,%d6
        jsr     0xFE0088
3:      bra.s   3b
okmsg:  .asciz  "BOOTCHECK GOOD"
badmsg: .asciz  "BOOTCHECK FAILED"
