#!/usr/bin/env bash
# mutants-hp340_hpib.sh - HP-IB register defects; tb_hp340_hpib must fail.
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh
MUT_TOP=hp340_hpib
MUT_TB=tb/tb_hp340_hpib.cpp
MUT_SRC="hp340_io/hp340_hpib.sv"
MUT_INC="hp340_io"
F=hp340_io/hp340_hpib.sv
mut_init
mutate "register 3 D7 reads 0" $F '
s = s.replace("3\x27d1: dout = {1\x27b1, c_int, 5\x27b00000, de};", "3\x27d1: dout = {1\x27b0, c_int, 5\x27b00000, de};")'
mutate "INT not shown" $F '
s = s.replace("3\x27d1: dout = {1\x27b1, c_int, 5\x27b00000, de};", "3\x27d1: dout = {1\x27b1, 1\x27b0, 5\x27b00000, de};")'
mutate "DE from D1" $F '
s = s.replace("if (wr && a[3:1] == 3\x27d1) de <= din[0];", "if (wr && a[3:1] == 3\x27d1) de <= din[1];")'
mutate "AC not inverted" $F '
s = s.replace("3\x27d2: dout = {1\x27b1, !c_cic,", "3\x27d2: dout = {1\x27b1, c_cic,")'
mutate "KBD NMI on D3" $F '
s = s.replace("3\x27b000, kbd_nmi, 1\x27b0, sys};", "2\x27b00, kbd_nmi, 2\x27b00, sys};")'
mutate "SYS on D1" $F '
s = s.replace("3\x27b000, kbd_nmi, 1\x27b0, sys};", "3\x27b000, kbd_nmi, sys, 1\x27b0};")'
mutate "parallel poll ignores the mask" $F '
s = s.replace("(dio & pp_mask) != 8\x27h00", "dio != 8\x27h00")'
mutate "parallel poll ignores IE" $F '
s = s.replace("if (pp_ie && ppoll && (dio & pp_mask) != 8\x27h00) pp_ir <= 1\x27b1;", "if (ppoll && (dio & pp_mask) != 8\x27h00) pp_ir <= 1\x27b1;")'
mutate "parallel poll outside a poll" $F '
s = s.replace("if (pp_ie && ppoll && (dio & pp_mask) != 8\x27h00)", "if (pp_ie && (dio & pp_mask) != 8\x27h00)")'
mutate "IR cleared by writing 1" $F '
s = s.replace("if (!din[6]) pp_ir <= 1\x27b0;", "if (din[6]) pp_ir <= 1\x27b0;")'
mutate "IR not an interrupt" $F '
s = s.replace("assign irq3 = c_int || (pp_ie && pp_ir);", "assign irq3 = c_int;")'
mutate "INT not an interrupt" $F '
s = s.replace("assign irq3 = c_int || (pp_ie && pp_ir);", "assign irq3 = pp_ie && pp_ir;")'
mutate "mask not kept" $F '
s = s.replace("if (wr && a[3:1] == 3\x27d4) pp_mask <= din;", "")'
mutate "controller at +0x01" $F '
s = s.replace("wire chip = a[4];", "wire chip = a[3];")'
mutate "controller strobed on even bytes" $F '
s = s.replace("assign c_cs  = go && chip && lds;", "assign c_cs  = go && chip;")'
mutate "reset leaves DE" $F '
s = s.replace("de <= 1\x27b0; pp_ie <= 1\x27b0;", "pp_ie <= 1\x27b0;")'
mutate "ID 0x01 (a 98624)" $F '
s = s.replace("3\x27d0: dout = 8\x27h80;", "3\x27d0: dout = 8\x27h01;")'
mut_done
