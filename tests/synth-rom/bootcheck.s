| bootcheck.s - a test boot block for the replacement boot ROM's checks
| (scripts/synth-rom-check.sh). Started by the ROM at $20000 from a floppy
| or a hard disk, it checks the hand-off (D0 $AAAA, A2 $20000, SP $480,
| supervisor with interrupts masked), reads block 1 back through the ROM's
| own entry ($FE0094 for a floppy, $FE0090 for a hard disk, as the Lisa OS
| loader calls them), checks its pattern, prints the outcome with $FE0088
| and leaves a word at $1000: $600D good, $BAD0 + the step that failed.
| $1002 holds $1B3 (the device the ROM says it started from).
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
        .text
start:
        | D7 always holds the code of the check that is running, so that fail
        | can store it.
        move.w  #0xBAD1,%d7
        cmp.l   #0xAAAA,%d0             | D0 on entry
        bne     fail
        move.w  #0xBAD2,%d7
        cmpa.l  #0x20000,%a2            | A2: where this block is
        bne     fail
        move.w  #0xBAD3,%d7
        cmpa.l  #0x480,%sp              | the stack
        bne     fail
        move.w  %sr,%d0                 | status register
        and.w   #0x2700,%d0             | supervisor bit and mask
        cmp.w   #0x2700,%d0             | supervisor, level 7
        bne     fail
        move.b  0x1B3.w,0x1003.w        | device started from, to $1003
        clr.b   0x1002.w                | $1002: high byte 0
        | block 1: a floppy if A1 is the 12-byte tag buffer, else the hard disk
        move.w  #0xBAD4,%d7
        cmpa.l  #0x1FFF4,%a1
        bne.s   hd                      | not the tag buffer: hard disk
        move.l  #0x80000100,%d1         | drive $80, side 0, sector 1, track 0
        tst.b   0x1B3.w                 | 0 can mean a Lisa 1
        bne.s   1f                      | not 0: drive $80 as above
        tst.b   0x2AF.w                 | a Lisa 1 started from its upper drive
        bne.s   1f
        | The Lisa 1's upper drive is drive 0.
        moveq   #0,%d1
        move.w  #0x0100,%d1             | drive 0, side 0, sector 1
1:      move.l  %d1,%d7                 | address again in D7, as the OS does
        movea.l #0x30000,%a1            | tags
        movea.l #0x30100,%a2            | data
        movea.l #0xFCC001,%a0           | controller's shared RAM
        movea.l #0xFCDD81,%a3           | command register
        move.l  #0x300000,%d2           | time to wait
        jsr     0xFE0094                | ROM: read a sector
        move.w  #0xBAD5,%d7
        bcs.s   fail                    | carry set: it failed
        bra.s   check
hd:     moveq   #1,%d1                  | D1: block 1
        movea.l #0x30000,%a1            | header
        movea.l #0x30100,%a2            | data
        move.l  #0x1200000,%d2          | time to wait
        moveq   #10,%d3                 | retries
        moveq   #3,%d4                  | threshold
        jsr     0xFE0090                | ROM: read a hard-disk block
        move.w  #0xBAD6,%d7
        bcs.s   fail                    | carry set: it failed
| The block must hold the words 0 to 255 in order.
check:  move.w  #0xBAD7,%d7
        movea.l #0x30100,%a2
        move.w  #255,%d1                | 256 words, less one
        moveq   #0,%d0                  | expected value
2:      cmp.w   (%a2)+,%d0              | compare and go on
        bne.s   fail
        addq.w  #1,%d0
        dbra    %d1,2b
        move.w  #0x600D,0x1000.w        | all is well
        lea     okmsg(%pc),%a3          | A3: the text for the screen
        bra.s   show
fail:   move.w  %d7,0x1000.w            | the code of the failed check
        lea     badmsg(%pc),%a3
show:   moveq   #20,%d5                 | row
        moveq   #4,%d6                  | column
        jsr     0xFE0088                | ROM: show the message
3:      bra.s   3b                      | stop here
okmsg:  .asciz  "BOOTCHECK GOOD"
badmsg: .asciz  "BOOTCHECK FAILED"
