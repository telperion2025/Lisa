| boot.s - the Carthage boot block (roadmap step 923).
|
| Block 0 of the ProFile or Widget. The boot ROM reads its 20-byte header
| to $1FFEC and its 512 data bytes to $20000, checks the header's file id
| (bytes 4-5) for $AAAA and jumps to $20000 (RM248.B PROBOOT, RM248.E
| HDRBUFR/FILEID/BOOTPAT) [C]. This block reads the kernel, block by block,
| through the ROM's own ProFile routine (the jump table's PROREAD at
| $FE0090: D1 block, A1 header buffer, A2 data buffer, D2 timeout, D3
| retries, D4 sparing threshold; carry set on error [C, RM248.B PROREAD,
| RM248.K jump table]) to KERNBASE, and jumps to it with A0 pointing at
| this block, whose last 32 bytes are the disk label (carthage/sys/disklabel.inc):
|
|   $1E0 'CRTG'   $1E4 first kernel block   $1E8 kernel blocks
|   $1EC kernel load address   $1F0 file system start   $1F4 its blocks
|   $1F8 swap start   $1FC swap blocks
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .text
        .globl  _start
_start:
        move.w  #0x2700,%sr
        | a5 finds this block wherever it was loaded.
        lea     _start(%pc),%a5
        | Without the label this is not a Carthage disk.
        cmp.l   #0x43525447,0x1E0(%a5)  | 'CRTG'
        bne.s   fail
        move.l  0x1E4(%a5),%d1          | first kernel block
        move.l  0x1E8(%a5),%d5          | blocks to read
        movea.l 0x1EC(%a5),%a2          | where
        | a4 keeps the address to jump to.
        movea.l %a2,%a4
1:      movea.l #0x1FF00,%a1            | the header goes here and is not kept
        move.l  #0x1200000,%d2          | the ROM's start-up timeout
        moveq   #10,%d3
        moveq   #3,%d4
        | PROREAD uses these registers, so they are saved round each call.
        movem.l %d1/%d5/%a2/%a4/%a5,-(%sp)
        jsr     0xFE0090                | PROREAD
        movem.l (%sp)+,%d1/%d5/%a2/%a4/%a5   | (MOVEM leaves the carry alone)
        bcs.s   fail
        | The next block, 512 bytes on.
        lea     512(%a2),%a2
        addq.l  #1,%d1
        subq.l  #1,%d5
        bne.s   1b
        movea.l %a5,%a0                 | the label, for the kernel
        jmp     (%a4)

| No label or a read error: a black bar across the top of the screen.
| 20 lines of 90 bytes, all ones.
fail:   movea.l 0x110.w,%a0             | prom_screen
        move.w  #90*20/4-1,%d0
2:      move.l  #-1,(%a0)+
        dbra    %d0,2b
3:      bra.s   3b
