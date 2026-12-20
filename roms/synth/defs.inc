| defs.inc - addresses and constants of the replacement boot ROM.
|
| The fixed ones come from docs/synthetic-roms-spec.md (low memory and the
| hand-off) and docs/research/hardware-notes.md (the hardware); the ROM's
| own variables are this ROM's choice, inside $180-$1FF and $240-$2FF.
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).

        .ifndef XL
        .equ    XL, 0
        .endif

| the screen
        .if     XL
        .equ    ROWBYTES, 76            | 608 dots
        .equ    SCREEN_H, 431
        .else
        .equ    ROWBYTES, 90            | 720 dots
        .equ    SCREEN_H, 364
        .endif
        .equ    CELL_H, 10              | lines per text row
        .equ    FONT_COUNT, 95          | font.s: characters 32-126

| MMU (hardware notes section 3)
        .equ    SETUPON,  0xFCE010
        .equ    SETUPOFF, 0xFCE012
        .equ    SEG1OFF,  0xFCE008
        .equ    SEG1ON,   0xFCE00A
        .equ    SEG2OFF,  0xFCE00C
        .equ    SEG2ON,   0xFCE00E
        .equ    SLIM_RAM, 0x0700        | read/write, full length
        .equ    SLIM_IO,  0x0900
        .equ    SLIM_SPECIAL, 0x0F00
        .equ    SLIM_INVALID, 0x0C00
        .equ    SIGNATURE, 0x5E6D0000   | RAM sizing marks (and the segment)

| I/O
        .equ    VIDLATCH, 0xFCE800
        .equ    VROFF,    0xFCE018      | vertical retrace interrupt off, and cleared
        .equ    VRON,     0xFCE01A
        .equ    STATUS,   0xFCF801      | active low; bit 2 vertical retrace
        .equ    SCCB,     0xFCD241      | the serial chip's control ports
        .equ    SCCA,     0xFCD243
        .equ    PVIA,     0xFCD901      | parallel port VIA, registers 8 apart
        .equ    KVIA,     0xFCDD81      | keyboard (COPS) VIA, registers 2 apart
        .equ    VIA_ORB, 0
        .equ    VIA_ORA, 1
        .equ    VIA_DDRB, 2
        .equ    VIA_DDRA, 3
        .equ    VIA_T1LL, 6
        .equ    VIA_T1LH, 7
        .equ    VIA_T2CL, 8
        .equ    VIA_SR, 10
        .equ    VIA_ACR, 11
        .equ    VIA_PCR, 12
        .equ    VIA_IFR, 13
        .equ    VIA_IER, 14
        .equ    VIA_ORANH, 15
        .equ    FDC,      0xFCC001      | floppy controller shared RAM (odd bytes)
        .equ    PARAMMEM, 0xFCC181      | parameter memory, 64 bytes on odd addresses
        .equ    IOROMID,  0xFCC031

| low memory the software reads (spec section 6)
        .equ    PROM_SCREEN,   0x110
        .equ    PROM_BOOTDEV,  0x1B3
        .equ    PROM_MEMSIZE,  0x294
        .equ    PROM_BYTE0,    0x2A4
        .equ    PROM_REALSIZE, 0x2A8
        .equ    PROM_SYSTYPE,  0x2AF

| this ROM's own variables
        .equ    V_RAMERR,  0x240        | first failing RAM address + 1, or 0
        .equ    V_LATCH,   0x244        | the video latch value
        .equ    V_REGS,    0x248        | d0-a6 at an unexpected exception (60 bytes)
        .equ    V_TESTS,   0x284        | the self-test's failures, TEST_* bits
        .equ    V_MX,      0x286        | the pointer's place
        .equ    V_MY,      0x288

| self-test results (test.s; boot.pas names them)
        .equ    TEST_MMU,      0x01
        .equ    TEST_ROM,      0x02
        .equ    TEST_KVIA,     0x04
        .equ    TEST_PVIA,     0x08
        .equ    TEST_FDC,      0x10
        .equ    TEST_SCC,      0x20
        .equ    TEST_RETRACE,  0x40

| the hand-off (spec section 7)
        .equ    HANDOFF_SP, 0x480
        .equ    ROM_STACK,  0x10000     | the ROM's own stack while it works
        .equ    HDR_HD,     0x1FFEC     | 20-byte hard disk header
        .equ    HDR_FD,     0x1FFF4     | 12-byte floppy tag
        .equ    BOOTBLOCK,  0x20000
        .equ    BOOT_ID,    0xAAAA
        .equ    WARM,       0x57524D21  | a5 on the $84 path
        .equ    MONBUF,     0xE000      | the $84 message, copied
        .equ    MONBUF_LEN, 80
        .equ    BEEP_LOOPS, 40000       | about 0.15 s at 5 MHz
