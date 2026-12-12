#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [ ! -f m68kops.c ]; then
  cc -O2 -o /tmp/m68kmake m68kmake.c
  /tmp/m68kmake .
fi
printf 'void m68k_instruction_hook(unsigned int pc);\n' > /tmp/musashi_hook_decl.h
cc -O2 -I. \
  -DM68K_INSTRUCTION_HOOK=M68K_OPT_SPECIFY_HANDLER \
  -D'M68K_INSTRUCTION_CALLBACK(pc)=m68k_instruction_hook(pc)' \
  -include /tmp/musashi_hook_decl.h \
  -o musashi_harness harness.c m68kcpu.c m68kops.c softfloat/softfloat.c -lm
echo "built ./musashi_harness"
