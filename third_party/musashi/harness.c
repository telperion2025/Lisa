#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include "m68k.h"

static uint8_t *mem_buf = NULL;
static uint32_t mem_size = 0;
static int instr_limit = 0;
static int instr_count = 0;

unsigned int m68k_read_memory_8(unsigned int address) { return (address < mem_size) ? mem_buf[address] : 0; }
unsigned int m68k_read_memory_16(unsigned int address) { return (m68k_read_memory_8(address) << 8) | m68k_read_memory_8(address + 1); }
unsigned int m68k_read_memory_32(unsigned int address) { return (m68k_read_memory_16(address) << 16) | m68k_read_memory_16(address + 2); }
unsigned int m68k_read_disassembler_16(unsigned int address) { return m68k_read_memory_16(address); }
unsigned int m68k_read_disassembler_32(unsigned int address) { return m68k_read_memory_32(address); }
void m68k_write_memory_8(unsigned int address, unsigned int value) { if (address < mem_size) mem_buf[address] = value & 0xFF; }
void m68k_write_memory_16(unsigned int address, unsigned int value) { m68k_write_memory_8(address, (value >> 8) & 0xFF); m68k_write_memory_8(address + 1, value & 0xFF); }
void m68k_write_memory_32(unsigned int address, unsigned int value) { m68k_write_memory_16(address, (value >> 16) & 0xFFFF); m68k_write_memory_16(address + 2, value & 0xFFFF); }

void m68k_instruction_hook(unsigned int pc) {
    (void)pc;
    if (instr_count >= instr_limit) {
        m68k_end_timeslice();
    }
    instr_count++;
}

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "usage: %s <mem.bin> <mem_size> <start_pc_hex> <steps> [ssp_hex]\n", argv[0]);
        return 2;
    }
    const char *mem_path = argv[1];
    mem_size = (uint32_t)strtoul(argv[2], NULL, 0);
    uint32_t start_pc = (uint32_t)strtoul(argv[3], NULL, 16);
    instr_limit = atoi(argv[4]);
    uint32_t ssp = (argc > 5) ? (uint32_t)strtoul(argv[5], NULL, 16) : 0x10000;

    mem_buf = (uint8_t*)calloc(1, mem_size);
    if (!mem_buf) return 2;
    FILE *f = fopen(mem_path, "rb");
    if (!f) { perror("open"); return 2; }
    fread(mem_buf, 1, mem_size, f);
    fclose(f);

    m68k_init();
    m68k_set_cpu_type(M68K_CPU_TYPE_68000);
    m68k_pulse_reset();
    m68k_set_reg(M68K_REG_SP, ssp);
    m68k_set_reg(M68K_REG_PC, start_pc);

    while (instr_count < instr_limit) {
        m68k_execute(1000);
    }

    printf("PC=%08X\n", (unsigned)m68k_get_reg(NULL, M68K_REG_PC));
    printf("SR=%04X\n", (unsigned)m68k_get_reg(NULL, M68K_REG_SR) & 0xFFFF);
    for (int i = 0; i < 8; i++) printf("D%d=%08X\n", i, (unsigned)m68k_get_reg(NULL, M68K_REG_D0 + i));
    for (int i = 0; i < 8; i++) printf("A%d=%08X\n", i, (unsigned)m68k_get_reg(NULL, M68K_REG_A0 + i));
    printf("INSTR=%d\n", instr_count);
    return 0;
}
