/*
 * musashi_dasm: Musashi's 68000 disassembler as an independent decoder
 * for the Python assembler and disassembler tests
 * (tests/test_m1_asm_crosscheck.py).
 *
 * usage: musashi_dasm [cpu]   (cpu: 68000 (default), 68010, 68020, 68030, 68040)
 * Reads lines "ADDR HEXBYTES" on stdin (the bytes of one instruction,
 * with some padding after it) and prints "LENGTH<TAB>TEXT" for the first
 * instruction in them.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "m68k.h"

/* The instruction's bytes, and the address they are at; reads outside them
   give 0. */
static unsigned char buf[64];
static unsigned int base;

static unsigned int rd8(unsigned int a) { a -= base; return a < sizeof buf ? buf[a] : 0; }
/* Musashi's callbacks: everything is read from the buffer. */
unsigned int m68k_read_disassembler_16(unsigned int a) { return (rd8(a) << 8) | rd8(a + 1); }
unsigned int m68k_read_disassembler_32(unsigned int a) { return (m68k_read_disassembler_16(a) << 16) | m68k_read_disassembler_16(a + 2); }
unsigned int m68k_read_memory_8(unsigned int a) { return rd8(a); }
unsigned int m68k_read_memory_16(unsigned int a) { return m68k_read_disassembler_16(a); }
unsigned int m68k_read_memory_32(unsigned int a) { return m68k_read_disassembler_32(a); }
void m68k_write_memory_8(unsigned int a, unsigned int v) { (void)a; (void)v; }
void m68k_write_memory_16(unsigned int a, unsigned int v) { (void)a; (void)v; }
void m68k_write_memory_32(unsigned int a, unsigned int v) { (void)a; (void)v; }

int main(int argc, char **argv) {
    unsigned int type = M68K_CPU_TYPE_68000;
    /* The CPU type changes which instructions are valid. */
    if (argc > 1) {
        if (!strcmp(argv[1], "68010")) type = M68K_CPU_TYPE_68010;
        else if (!strcmp(argv[1], "68020")) type = M68K_CPU_TYPE_68020;
        else if (!strcmp(argv[1], "68030")) type = M68K_CPU_TYPE_68030;
        else if (!strcmp(argv[1], "68040")) type = M68K_CPU_TYPE_68040;
    }
    char line[512], text[256], hex[400];
    /* One instruction to a line. */
    while (fgets(line, sizeof line, stdin)) {
        memset(buf, 0, sizeof buf);
        if (sscanf(line, "%x %399s", &base, hex) != 2) continue;
        size_t n = strlen(hex) / 2;
        for (size_t i = 0; i < n && i < sizeof buf; i++) {
            unsigned int b; sscanf(hex + 2 * i, "%2x", &b); buf[i] = (unsigned char)b;
        }
        unsigned int len = m68k_disassemble(text, base, type);
        printf("%u\t%s\n", len, text);
    }
    return 0;
}
