| disk.s - the replacement boot ROM's disk reads: the ProFile/Widget on
| the parallel port ($FE0090) and the floppy controller ($FE0094), and the
| small device helpers boot.pas calls.
|
| Sources: the calling conventions in docs/synthetic-roms-spec.md section 3;
| the ProFile handshake in docs/research/hardware-notes.md section 6 and
| lisarun's drive model (pascal/src/profile.pas); the floppy controller's
| shared-RAM commands in hardware-notes section 5 and lisarun's model
| (pascal/src/floppyctl.pas). The order of the steps is set by the drive
| and controller protocols.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .include "defs.inc"

        .equ    ERR_NODRIVE,  1         | nothing on the parallel port
        .equ    ERR_TIMEOUT,  2         | the drive did not answer in time
        .equ    ERR_RESPONSE, 3         | the drive answered the wrong byte
        .equ    ERR_STATUS,   4         | the drive reported an error
        .equ    FDERR_TIMEOUT, 0x40     | the controller did not answer in time

| the floppy controller's shared RAM, as offsets from FDC
        .equ    FD_GO,     0
        .equ    FD_CMD,    2
        .equ    FD_DRIVE,  4
        .equ    FD_SIDE,   6
        .equ    FD_SECTOR, 8
        .equ    FD_TRACK,  10
        .equ    FD_ERR,    0x10
        .equ    FD_CLAMP,  0x40         | the Sony drive's disk is clamped
        .equ    FD_TW1IN,  0x4A         | a disk in the Lisa 1's upper drive
        .equ    FD_TW2IN,  0x4E         | ... the lower drive
        .equ    FD_IST,    0x5E
        .equ    FD_TAG,    0x3E8
        .equ    FD_DATA,   0x400

        .equ    V_HDSTAT, 0x284         | the last failing read's status / code
        .equ    V_FDERR,  0x288

        .text
| ------------------------------------------------------------------
| $FE0090: read a hard disk block. In: D1 the block (24 bits), A1 the
| 20-byte header buffer, A2 the 512-byte data buffer, D2 a timeout (polls
| of the drive), D3.B the drive's retry count, D4.B its sparing threshold.
| Out: carry clear, D0 0 and A0 the parallel VIA ($FCD901); or carry set,
| D0 the error and D1 the drive's four status bytes. Other registers are
| kept. Three tries.
        .globl  hd_read
hd_read:
        movem.l %d1-%d7/%a1-%a3,-(%sp)
        | The registers the caller wants back are on the stack; d6 counts the
        | tries.
        lea     PVIA,%a0
        moveq   #2,%d6
1:      bsr     hd_once
        beq.s   2f
        | The results go through low memory, since the registers are about to
        | be restored.
        move.l  %d0,V_FDERR+4.w
        dbra    %d6,1b
        move.l  %d7,V_HDSTAT.w
        movem.l (%sp)+,%d1-%d7/%a1-%a3
        move.l  V_FDERR+4.w,%d0
        move.l  V_HDSTAT.w,%d1
        ori.b   #1,%ccr
        rts
2:      movem.l (%sp)+,%d1-%d7/%a1-%a3
        moveq   #0,%d0                  | (clears the carry)
        rts

| One read: d1 block, a1/a2 buffers, d2 timeout, d3/d4 the drive's
| parameters, a0 the VIA. Out: d0 0 (Z) or an error; d7 the status.
| Uses d0, d5, d7, a3.
| The state of the port: the lines ENBL, DIR and CMD, then whether a drive
| answers.
hd_once:
        or.b    #0x1C,VIA_DDRB*8(%a0)   | PB2 ENBL, PB3 DIR, PB4 CMD out
        bclr    #2,(%a0)                | enabled
        bclr    #3,(%a0)                | the host drives port A
        bset    #4,(%a0)                | CMD released
        moveq   #ERR_NODRIVE,%d0
        btst    #0,(%a0)                | OCD: 0 when a drive is connected
        bne     9f
        btst    #1,(%a0)                | and an idle drive is not busy
        beq     9f
        moveq   #1,%d5                  | the drive answers $01 to CMD
        bsr     hd_shake
        bne     9f
        | Send the six command bytes on port A.
        move.b  #0xFF,VIA_DDRA*8(%a0)
        clr.b   VIA_ORA*8(%a0)          | command 0: read
        move.l  %d1,%d0
        swap    %d0
        move.b  %d0,VIA_ORA*8(%a0)      | the block, high byte first
        move.w  %d1,%d0
        lsr.w   #8,%d0
        move.b  %d0,VIA_ORA*8(%a0)
        move.b  %d1,VIA_ORA*8(%a0)
        move.b  %d3,VIA_ORA*8(%a0)      | retries
        move.b  %d4,VIA_ORA*8(%a0)      | sparing threshold
        moveq   #2,%d5                  | and $02 (read + 2) to the command
        bsr     hd_shake
        bne     9f
        bsr     hd_ready                | the drive reads the block
        bne     9f
        clr.b   VIA_DDRA*8(%a0)
        bset    #3,(%a0)                | the drive drives port A
        moveq   #3,%d5
| Four status bytes, gathered into d7.
1:      lsl.l   #8,%d7
        move.b  VIA_ORA*8(%a0),%d7
        dbra    %d5,1b
        movea.l %a1,%a3
        | 20 bytes of header, then 512 of data.
        moveq   #19,%d5
2:      move.b  VIA_ORA*8(%a0),(%a3)+
        dbra    %d5,2b
        movea.l %a2,%a3
        move.w  #511,%d5
3:      move.b  VIA_ORA*8(%a0),(%a3)+
        dbra    %d5,3b
        | The bus back to the host, and look at the status.
        bclr    #3,(%a0)
        move.l  %d7,%d0
        rol.l   #8,%d0
        tst.b   %d0                     | the first status byte: errors
        beq.s   4f
        moveq   #ERR_STATUS,%d0
        rts
4:      moveq   #0,%d0
9:      tst.l   %d0
        rts

| hd_shake: one handshake. CMD asserted, the drive's answer must be d5.b;
| answered $55 and CMD released. Out: d0 0 (Z) or an error.
hd_shake:
        bsr     hd_ready
        bne     9f
        clr.b   VIA_DDRA*8(%a0)
        bset    #3,(%a0)                | the drive drives port A
        bclr    #4,(%a0)                | CMD
        | Wait at most d2 polls for the answer.
        move.l  %d2,%d0
1:      btst    #1,(%a0)                | BSY: 0 when the drive has answered
        beq.s   2f
        subq.l  #1,%d0
        bne.s   1b
        bset    #4,(%a0)
        bclr    #3,(%a0)
        moveq   #ERR_TIMEOUT,%d0
        rts
| Take the answer, turn the bus round, and compare.
2:      move.b  VIA_ORANH*8(%a0),%d0
        bclr    #3,(%a0)
        move.b  #0xFF,VIA_DDRA*8(%a0)
        cmp.b   %d5,%d0
        bne.s   3f
        | The right answer is acknowledged with $55.
        move.b  #0x55,VIA_ORANH*8(%a0)
        bset    #4,(%a0)
        moveq   #0,%d0
9:      rts
3:      move.b  #0xAA,VIA_ORANH*8(%a0)  | not $55: the drive gives up
        bset    #4,(%a0)
        moveq   #ERR_RESPONSE,%d0
        rts

| hd_ready: wait for BSY to read 1. Out: d0 0 (Z) or a timeout.
hd_ready:
        move.l  %d2,%d0
1:      btst    #1,(%a0)
        bne.s   2f
        subq.l  #1,%d0
        bne.s   1b
        moveq   #ERR_TIMEOUT,%d0
        rts
2:      moveq   #0,%d0
        rts

| ------------------------------------------------------------------
| $FE0094: read a floppy sector. In: D1 drive << 24 | side << 16 |
| sector << 8 | track (drive $80: the Sony drive, or the Lisa 1's lower
| Twiggy; $00 the upper Twiggy), A1 the 12-byte tag buffer, A2 the
| 512-byte data buffer, D2 a timeout. Out: carry clear and every register
| kept; or carry set and D0 the controller's error code.
        .globl  fd_read
fd_read:
        movem.l %d0-%d7/%a0-%a3,-(%sp)
        lea     FDC,%a0
        | d6 the drive, d4 the bit that enables its interrupts, d5 the bit
        | that shows its command is done.
        move.l  %d1,%d6
        rol.l   #8,%d6                  | d6.b the drive byte
        moveq   #0x08,%d4               | the upper drive's interrupt bit
        moveq   #0x04,%d5               | and its command-done bit
        tst.b   %d6
        bpl.s   1f
        move.b  #0x80,%d4
        moveq   #0x40,%d5
1:      move.b  %d4,%d3
        move.b  #0x86,%d0               | its interrupts enabled
        bsr     fd_go
        bne.s   8f
        st      %d3
        move.b  #0x85,%d0               | its status cleared
        bsr     fd_go
        bne.s   8f
        | The command block: drive, side, sector and track from d1.
        move.b  %d6,FD_DRIVE(%a0)
        move.l  %d1,%d0
        swap    %d0
        move.b  %d0,FD_SIDE(%a0)
        move.w  %d1,%d0
        lsr.w   #8,%d0
        move.b  %d0,FD_SECTOR(%a0)
        move.b  %d1,FD_TRACK(%a0)
        | Go byte $81 starts a disk command.
        clr.b   %d3                     | command 0: read
        move.b  #0x81,%d0
        bsr     fd_go
        bne.s   8f
        move.l  %d2,%d7
| Wait for the done bit.
2:      move.b  FD_IST(%a0),%d0
        and.b   %d5,%d0
        bne.s   3f
        subq.l  #1,%d7
        bne.s   2b
        moveq   #FDERR_TIMEOUT,%d0
        bra.s   8f
| The error code first, because clearing the interrupt is another command.
3:      moveq   #0,%d6
        move.b  FD_ERR(%a0),%d6
        st      %d3
        move.b  #0x85,%d0
        bsr     fd_go
        move.l  %d6,%d0
        bne.s   8f
        | The shared RAM answers on odd addresses only, so the pointer moves
        | two bytes a step.
        lea     FD_TAG(%a0),%a3
        moveq   #11,%d0
4:      move.b  (%a3),(%a1)+
        addq.l  #2,%a3
        dbra    %d0,4b
        lea     FD_DATA(%a0),%a3
        move.w  #511,%d0
5:      move.b  (%a3),(%a2)+
        addq.l  #2,%a3
        dbra    %d0,5b
        movem.l (%sp)+,%d0-%d7/%a0-%a3
        andi.b  #0xFE,%ccr
        rts
8:      move.l  %d0,V_FDERR.w
        movem.l (%sp)+,%d0-%d7/%a0-%a3
        move.l  V_FDERR.w,%d0
        ori.b   #1,%ccr
        rts

| fd_go: give the controller go byte d0.b with d3.b in its command byte,
| once it is idle, and wait for it to take it. Out: d0 0 (Z) or a timeout.
fd_go:
        | d7 counts polls; the caller's is kept.
        move.l  %d7,-(%sp)
        move.l  %d2,%d7
1:      tst.b   FD_GO(%a0)
        beq.s   2f
        subq.l  #1,%d7
        bne.s   1b
        bra.s   8f
2:      move.b  %d3,FD_CMD(%a0)
        move.b  %d0,FD_GO(%a0)
        move.l  %d2,%d7
3:      tst.b   FD_GO(%a0)
        beq.s   4f
        subq.l  #1,%d7
        bne.s   3b
8:      move.l  (%sp)+,%d7
        moveq   #FDERR_TIMEOUT,%d0
        rts
4:      move.l  (%sp)+,%d7
        moveq   #0,%d0
        rts

| ------------------------------------------------------------------
| Helpers for boot.pas (Free Pascal's register convention: integers in
| d0, d1, pointers in a0, a1, result in d0; d0-d1/a0-a1 scratch).

| function hd_attached: LongInt - 1 if a drive is on the parallel port.
        .globl  hd_attached
hd_attached:
        lea     PVIA,%a0
        and.b   #0xFC,VIA_DDRB*8(%a0)   | PB0 OCD and PB1 BSY in
        moveq   #0,%d0
        btst    #0,(%a0)                | OCD: 0 when a cable is connected
        bne.s   1f
        btst    #1,(%a0)                | BSY: an idle drive reads 1
        beq.s   1f
        moveq   #1,%d0
1:      rts

| function fd_inserted(drive: LongInt): LongInt - 1 if a disk is in the
| drive (0 the Lisa 1's upper Twiggy, 1 the lower or the Sony drive).
        .globl  fd_inserted
fd_inserted:
        lea     FDC,%a0
        moveq   #0,%d1
        move.b  IOROMID,%d1
        bmi.s   2f                      | a Lisa 2 controller: one drive
        | On a Lisa 1 the drive chooses the byte to look at.
        tst.l   %d0
        bne.s   1f
        move.b  FD_TW1IN(%a0),%d1
        bra.s   3f
1:      move.b  FD_TW2IN(%a0),%d1
        bra.s   3f
2:      move.b  FD_CLAMP(%a0),%d1
3:      moveq   #0,%d0
        tst.b   %d1
        beq.s   4f
        moveq   #1,%d0
4:      rts

| function io_rom_id: LongInt - the floppy controller ROM's id byte.
        .globl  io_rom_id
io_rom_id:
        moveq   #0,%d0
        move.b  IOROMID,%d0
        rts

| function read_hd(block: LongInt; header, data: Pointer): LongInt
        .globl  read_hd
read_hd:
        movem.l %d2-%d4/%a2,-(%sp)
        | From Pascal's registers to $FE0090's, with a generous timeout.
        move.l  %d0,%d1
        movea.l %a1,%a2
        movea.l %a0,%a1
        move.l  #0x400000,%d2
        moveq   #10,%d3
        moveq   #3,%d4
        bsr     hd_read
        movem.l (%sp)+,%d2-%d4/%a2
        rts

| function read_fd(code: LongInt; tag, data: Pointer): LongInt -
| code as $FE0094's D1.
        .globl  read_fd
read_fd:
        movem.l %d2/%a2,-(%sp)
        move.l  %d0,%d1
        | The same for $FE0094.
        movea.l %a1,%a2
        movea.l %a0,%a1
        move.l  #0x300000,%d2
        moveq   #0,%d0
        bsr     fd_read
        bcc.s   1f
        | An error code of 0 with the carry set is still an error: -1.
        tst.l   %d0
        bne.s   1f
        moveq   #-1,%d0
1:      movem.l (%sp)+,%d2/%a2
        rts

| function pram_sum: LongInt - parameter memory's sum ($FE00BC's), 0 when
| it is good.
        .globl  pram_sum
pram_sum:
        move.l  %d2,-(%sp)
        | As cksum, on all 32 words of parameter memory.
        lea     PARAMMEM,%a0
        moveq   #0,%d0
        moveq   #31,%d1
1:      movep.w 0(%a0),%d2
        addq.l  #4,%a0
        add.w   %d2,%d0
        rol.w   #1,%d0
        dbra    %d1,1b
        move.l  (%sp)+,%d2
        rts

| function cops_byte: LongInt - the next byte from the COPS (keyboard,
| mouse, reset codes), or -1 if none is waiting. The byte is latched on
| the keyboard VIA's port A with CA1 (IFR bit 1); reading port A takes it
| [hardware notes; lisarun pascal/src/cops.pas].
        .globl  cops_byte
cops_byte:
        lea     KVIA,%a0
        clr.b   VIA_DDRA*2(%a0)         | port A in
        moveq   #-1,%d0
        | Is a byte latched?
        btst    #1,VIA_IFR*2(%a0)
        beq.s   1f
        moveq   #0,%d0
        move.b  VIA_ORA*2(%a0),%d0
1:      rts

| function slot_id(slot): LongInt - the id word of the card in expansion
| slot 0-2 (its ID ROM's first two bytes, on the odd addresses from the
| slot's base $FC0000 + $4000 * slot), or 0 when the slot is empty. An
| empty slot answers with a bus error [hardware notes; lisarun lisabus
| comment 3], so the bus error vector is ours while we look. The stack
| pointer to go back to is kept in V_REGS, unused at that time.
        .globl  slot_id
slot_id:
        | Put our own bus error handler in its place for a moment.
        move.l  8.w,-(%sp)
        lea     slot_berr(%pc),%a0
        move.l  %a0,8.w
        move.l  %sp,V_REGS.w
        movea.l #0xFC0001,%a0
        | The slot's base address, then its two id bytes.
        mulu    #0x4000,%d0
        adda.l  %d0,%a0
        moveq   #0,%d0
        move.b  (%a0),%d0
        lsl.w   #8,%d0
        move.b  2(%a0),%d0
slot_out:
        move.l  (%sp)+,8.w
        rts
slot_berr:
        | The exception's frame goes when the stack pointer is put back.
        movea.l V_REGS.w,%sp
        moveq   #0,%d0
        bra.s   slot_out

| procedure card_start(slot) - runs the start-up code of the card in a
| slot (roms/synth/card.s has the layout): copies it to BOOTBLOCK and
| calls it with D1 the id and A1 the slot base + 1.
        .globl  card_start
card_start:
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        | The slot's base + 1.
        movea.l #0xFC0001,%a1
        mulu    #0x4000,%d0
        adda.l  %d0,%a1
        move.b  4(%a1),%d2              | the code's length, ROM bytes 2-3
        lsl.w   #8,%d2
        move.b  6(%a1),%d2
        lea     8(%a1),%a0              | the code, from ROM byte 4
        movea.l #BOOTBLOCK,%a2
        | The loop starts at its test, so a length of 0 copies nothing.
        bra.s   2f
1:      move.b  (%a0),(%a2)+
        addq.l  #2,%a0
2:      dbra    %d2,1b
        move.b  (%a1),%d1
        lsl.w   #8,%d1
        move.b  2(%a1),%d1
        move.w  #0x2710,%sr             | as at ROM H's call [spec section 8, the golden file]
        jsr     BOOTBLOCK
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts
