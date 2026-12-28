/*
 * musashi_vectors: random single-instruction 68000 test vectors, with
 * Musashi's results, for checking the Free Pascal core (pascal/tests/cpuvec).
 *
 * usage: musashi_vectors <out.bin> <count> <seed> [opcode_lo opcode_hi]
 *
 * Memory model shared with cpuvec.pas: 24-bit addresses; the 12 bytes at
 * the start PC hold the instruction stream; every other unwritten byte is
 * mem_hash(addr). Each record (little-endian uint32 unless noted):
 *   in : d0-d7 a0-a6 usp ssp sr pc, code[6] (uint16)
 *   out: d0-d7 a0-a6 usp ssp sr pc, nwrites, then MAXW x (addr, value),
 *        then the clock cycles Musashi counted
 * Writes are the final value of each byte written, sorted by address.
 *
 * Built with -DVECTORS_EXC (and Musashi's trace and address-error
 * emulation on; see the Makefile's musashi_vectors_exc), half the vectors
 * start with the trace bit set and a quarter of the address registers
 * and stack pointers are odd, to check trace and address error
 * exceptions.
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include "m68k.h"

#define MAXW 96

/* The start PC and the instruction's bytes, then every byte written so far. */
static uint32_t code_pc;
static uint8_t code_bytes[12];
static uint32_t w_addr[4096];
static uint8_t w_val[4096];
static int nw;

/* The value of a byte nobody has written. */
static uint8_t mem_hash(uint32_t a) { return (uint8_t)((a * 0x9E3779B1u) >> 24); }

static int find_w(uint32_t a) { for (int i = 0; i < nw; i++) if (w_addr[i] == a) return i; return -1; }

/* The order matters: a written byte, then the code, then the hash. */
unsigned int m68k_read_memory_8(unsigned int address) {
    uint32_t a = address & 0xFFFFFF;
    int i = find_w(a);
    if (i >= 0) return w_val[i];
    uint32_t off = (a - code_pc) & 0xFFFFFF;
    if (off < 12) return code_bytes[off];
    return mem_hash(a);
}
unsigned int m68k_read_memory_16(unsigned int a) { return (m68k_read_memory_8(a) << 8) | m68k_read_memory_8(a + 1); }
unsigned int m68k_read_memory_32(unsigned int a) { return (m68k_read_memory_16(a) << 16) | m68k_read_memory_16(a + 2); }
unsigned int m68k_read_disassembler_16(unsigned int a) { return m68k_read_memory_16(a); }
unsigned int m68k_read_disassembler_32(unsigned int a) { return m68k_read_memory_32(a); }
/* Writing a byte again replaces its value. */
void m68k_write_memory_8(unsigned int address, unsigned int value) {
    uint32_t a = address & 0xFFFFFF;
    int i = find_w(a);
    if (i < 0) { if (nw >= 4096) return; i = nw++; w_addr[i] = a; }
    w_val[i] = value & 0xFF;
}
void m68k_write_memory_16(unsigned int a, unsigned int v) { m68k_write_memory_8(a, v >> 8); m68k_write_memory_8(a + 1, v); }
void m68k_write_memory_32(unsigned int a, unsigned int v) { m68k_write_memory_16(a, v >> 16); m68k_write_memory_16(a + 2, v); }

/* xorshift64: fast, and the same numbers for the same seed. */
static uint64_t rs;
static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 16); }

static void put32(FILE *f, uint32_t v) { uint8_t b[4] = {v, v >> 8, v >> 16, v >> 24}; fwrite(b, 1, 4, f); }
static void put16(FILE *f, uint16_t v) { uint8_t b[2] = {v, v >> 8}; fwrite(b, 1, 2, f); }

/* The registers in the order cpuvec.pas reads them. */
static void dump_state(FILE *f) {
    for (int i = 0; i < 8; i++) put32(f, m68k_get_reg(NULL, M68K_REG_D0 + i));
    for (int i = 0; i < 7; i++) put32(f, m68k_get_reg(NULL, M68K_REG_A0 + i));
    put32(f, m68k_get_reg(NULL, M68K_REG_USP));
    put32(f, m68k_get_reg(NULL, M68K_REG_ISP));
    put32(f, m68k_get_reg(NULL, M68K_REG_SR) & 0xFFFF);
    put32(f, m68k_get_reg(NULL, M68K_REG_PC));
}

static int cmp_u32(const void *x, const void *y) {
    uint32_t a = *(const uint32_t *)x, b = *(const uint32_t *)y; return a < b ? -1 : a > b;
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s out.bin count seed [op_lo op_hi]\n", argv[0]); return 2; }
    FILE *out = fopen(argv[1], "wb");
    if (!out) { perror("open"); return 2; }
    int count = atoi(argv[2]);
    rs = strtoull(argv[3], NULL, 0) * 0x9E3779B97F4A7C15ull + 1;
    uint32_t op_lo = argc > 5 ? strtoul(argv[4], NULL, 0) : 0, op_hi = argc > 5 ? strtoul(argv[5], NULL, 0) : 0xFFFF;

    m68k_init();
    m68k_set_cpu_type(M68K_CPU_TYPE_68000);
    for (int n = 0; n < count; n++) {
        /* A random state and a random instruction. */
        uint32_t d[8], a[7], usp, ssp, sr, pc;
        uint16_t code[6];
        for (int i = 0; i < 8; i++) d[i] = rnd() ^ (rnd() << 16);
        /* small values often, to reach zero/negative/edge flags */
        for (int i = 0; i < 8; i++) if ((rnd() & 3) == 0) d[i] = (rnd() & 7) ? (rnd() & 0xFF) : (rnd() & 1 ? 0 : 0x80000000u);
        for (int i = 0; i < 7; i++) a[i] = (rnd() ^ (rnd() << 16)) & 0x00FFFFFE;
        usp = (rnd() ^ (rnd() << 16)) & 0x00FFFFFE;
        ssp = (rnd() ^ (rnd() << 16)) & 0x00FFFFFE;
        sr = rnd() & 0x271F;                     /* no trace bits */
        pc = (rnd() ^ (rnd() << 16)) & 0x00FFFFFE;
#ifdef VECTORS_EXC
        if (rnd() & 1) sr |= 0x8000;             /* T1: trace */
        for (int i = 0; i < 7; i++) if ((rnd() & 3) == 0) a[i] |= 1;
        if ((rnd() & 7) == 0) usp |= 1;
        if ((rnd() & 7) == 0) ssp |= 1;
#endif
        code[0] = (uint16_t)(op_lo + rnd() % (op_hi - op_lo + 1));
        for (int i = 1; i < 6; i++) code[i] = rnd();

        nw = 0;
        code_pc = pc;
        for (int i = 0; i < 6; i++) { code_bytes[2 * i] = code[i] >> 8; code_bytes[2 * i + 1] = code[i]; }

        /* Reset first, so that nothing is left of the last vector. */
        m68k_pulse_reset();
        m68k_execute(1);                         /* eats the reset cycles only */
        nw = 0;
        m68k_set_reg(M68K_REG_SR, sr);
        m68k_set_reg(M68K_REG_USP, usp);
        m68k_set_reg(M68K_REG_ISP, ssp);
        for (int i = 0; i < 8; i++) m68k_set_reg(M68K_REG_D0 + i, d[i]);
        for (int i = 0; i < 7; i++) m68k_set_reg(M68K_REG_A0 + i, a[i]);
        m68k_set_reg(M68K_REG_PC, pc);
        /* One cycle asked for runs exactly one instruction. */
        int cycles = m68k_execute(1);

        for (int i = 0; i < 8; i++) put32(out, d[i]);
        for (int i = 0; i < 7; i++) put32(out, a[i]);
        put32(out, usp); put32(out, ssp); put32(out, sr); put32(out, pc);
        for (int i = 0; i < 6; i++) put16(out, code[i]);

        dump_state(out);
        /* sort writes by address */
        uint32_t pairs[4096][2];
        for (int i = 0; i < nw; i++) { pairs[i][0] = w_addr[i]; pairs[i][1] = w_val[i]; }
        qsort(pairs, nw, sizeof pairs[0], cmp_u32);
        /* The count is the true one, even if not all writes fit the record. */
        int k = nw > MAXW ? MAXW : nw;
        put32(out, nw);
        for (int i = 0; i < MAXW; i++) { put32(out, i < k ? pairs[i][0] : 0); put32(out, i < k ? pairs[i][1] : 0); }
        put32(out, (uint32_t)cycles);
    }
    fclose(out);
    return 0;
}
