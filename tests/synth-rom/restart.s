| restart.s - a test boot block: sets segment 0 invalid in the MMU's
| context 0, as software would leave the map, and calls $FE0080
| (restart); the ROM must start again and boot this block again.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
        .text
        | (setup mode hides RAM where address bit 14 is clear, so the
        | part that runs in it is copied to $24000 first)
start:  lea     stub(%pc),%a0           | from here
        lea     0x24000,%a1             | to there
        moveq   #31,%d0                 | 32 words
1:      move.w  (%a0)+,(%a1)+
        dbra    %d0,1b
        jmp     0x24000                 | go on in the copy
        | segment 0 invalid in context 0, then the ROM's restart entry
stub:   move.w  #0x2700,%sr             | no interrupts
        tst.b   0xFCE010                | setup mode on
        move.w  #0x0C00,0x8000.l        | segment 0: access not allowed
        tst.b   0xFCE012                | setup mode off
        jmp     0xFE0080                | ROM: restart
