#!/usr/bin/env bash
# mutants-hp340_glue.sh - put decode, timer and register defects back;
# tb_hp340_glue must fail on each.
#
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh

MUT_TOP=hp340_glue
MUT_TB=tb/tb_hp340_glue.cpp
MUT_SRC="hp340_glue/hp340_glue.sv"
MUT_INC="hp340_glue"
MUT_TOP_PARAMS="-GBUS_TIMEOUT=10"
F=hp340_glue/hp340_glue.sv
mut_init

# ---- decode ----
mutate "ROM 64 KiB" $F '
s = s.replace("wire in_rom    = a[31:17] == 15\x27d0;", "wire in_rom    = a[31:16] == 16\x27d0;")'
mutate "ROM ignores A31..24" $F '
s = s.replace("wire in_rom    = a[31:17] == 15\x27d0;", "wire in_rom    = a[23:17] == 7\x27d0;")'
mutate "ROM writes are ROM reads" $F '
s = s.replace("assign rom  = as && in_rom && rw;", "assign rom  = as && in_rom;")'
mutate "frame buffer 2 MiB" $F '
s = s.replace("wire in_fb     = lo24 && a[23:20] == 4\x27h2;", "wire in_fb     = lo24 && a[23:21] == 3\x27b001;")'
mutate "8042 at 0x430000" $F '
s = s.replace("a[23:16] == 8\x27h42;", "a[23:16] == 8\x27h43;")'
mutate "8042 only its first 32 KiB" $F '
s = s.replace("wire in_hil    = lo24 && a[23:16] == 8\x27h42;", "wire in_hil    = lo24 && a[23:15] == 9\x27h084;")'
mutate "HP-IB at 0x480000" $F '
s = s.replace("a[23:16] == 8\x27h47;", "a[23:16] == 8\x27h48;")'
mutate "display at 0x570000" $F '
s = s.replace("a[23:16] == 8\x27h56;", "a[23:16] == 8\x27h57;")'
mutate "6840 at 0x5F0000" $F '
s = s.replace("a[23:14] == 10\x27b0101_1111_10;   // 5F8000", "a[23:16] == 8\x27h5F;   // 5F8000")'
mutate "RS-232 at select code 8" $F '
s = s.replace("a[20:16] == 5\x27d9;", "a[20:16] == 5\x27d8;")'
mutate "RS-232 also in DIO-II space" $F '
s = s.replace("assign dca  = as && in_dio1 && a[20:16] == 5\x27d9;", "assign dca  = as && a[20:16] == 5\x27d9 && a[23:21] == 3\x27b011;")'
mutate "select codes from 0x400000" $F '
s = s.replace("sc = {3\x27b000, a[20:16]};", "sc = {3\x27b000, a[20:16] - 5\x27d2};")'
mutate "DIO-II select codes from 128" $F '
s = s.replace("sc = 8\x27d128 + {1\x27b0, a[28:22]};", "sc = 8\x27d124 + {1\x27b0, a[28:22]};")'
mutate "0x20000000 is a select code" $F '
s = s.replace("wire in_dio2   = a[31:29] == 3\x27b000 && a[28:24] != 5\x27d0;", "wire in_dio2   = a[31:30] == 2\x27b00 && a[29:24] != 6\x27d0;")'
mutate "decode ignores as" $F '
s = s.replace("assign hil  = as && in_hil;", "assign hil  = in_hil;")'

mutate "DMA at 0x510000" $F '
s = s.replace("wire in_dma    = lo24 && a[23:16] == 8\x27h50;", "wire in_dma    = lo24 && a[23:16] == 8\x27h51;")'
mutate "DMA only its first 32 KiB" $F '
s = s.replace("wire in_dma    = lo24 && a[23:16] == 8\x27h50;", "wire in_dma    = lo24 && a[23:15] == 9\x27h0A0;")'
mutate "DMA also at 0x01500000" $F '
s = s.replace("wire in_dma    = lo24 && a[23:16] == 8\x27h50;", "wire in_dma    = a[23:16] == 8\x27h50;")'
mutate "DMA ignores as" $F '
s = s.replace("assign dma  = as && in_dma;", "assign dma  = in_dma;")'

# ---- the timer ----
mutate "timeout one clock late" $F '
s = s.replace("berr = as && !dtack && !ack && tmo == TW\x27(BUS_TIMEOUT);", "berr = as && !dtack && !ack && tmo == TW\x27(BUS_TIMEOUT) && as_q && tmo != 0 && first == 0 && 0;")'
mutate "timer not stopped by dtack" $F '
s = s.replace("berr = as && !dtack && !ack", "berr = as && !ack")'
mutate "timer not restarted between cycles" $F '
s = s.replace("if (rst || !as || dtack || ack) tmo <= \x270;", "if (rst || dtack || ack) tmo <= \x270;")'
mutate "timer counts one too few" $F '
s = s.replace("tmo == TW\x27(BUS_TIMEOUT);", "tmo == TW\x27(BUS_TIMEOUT - 1);")'

# ---- registers ----
mutate "LED from the even byte" $F '
s = s.replace("wire led_wr  = first && in_rom && !rw && lds;", "wire led_wr  = first && in_rom && !rw;")
s = s.replace("if (led_wr) led <= din[7:0];", "if (led_wr) led <= uds ? din[15:8] : din[7:0];")'
mutate "LEDs on after reset" $F '
s = s.replace("led <= 8\x27hFF;", "led <= 8\x27h00;")'
mutate "a ROM write is a bus error" $F '
s = s.replace("wire own = (in_rom && !rw) ||", "wire own =")'
mutate "coprocessor register 8 bytes" $F '
s = s.replace("cp[{a[3:1], 1\x27b0}] <= din[15:8];", "cp[{1\x27b0, a[2:1], 1\x27b0}] <= din[15:8];")'
mutate "coprocessor byte lanes swapped" $F '
s = s.replace("assign dout    = in_cpctl ? {cp[{a[3:1], 1\x27b0}], cp[{a[3:1], 1\x27b1}]}", "assign dout    = in_cpctl ? {cp[{a[3:1], 1\x27b1}], cp[{a[3:1], 1\x27b0}]}")'
mutate "coprocessor write ignores the strobes" $F '
s = s.replace("if (lds) cp[{a[3:1], 1\x27b1}] <= din[7:0];", "cp[{a[3:1], 1\x27b1}] <= din[7:0];")'
mutate "coprocessor register not reset" $F '
s = s.replace("for (int i = 0; i < 16; i++) cp[i] <= 8\x27h00;", "")'
mutate "parity read never a bus error" $F '
s = s.replace("(in_parity && (!rw || parity_err))", "in_parity")'
mutate "parity enable from D1" $F '
s = s.replace("parity_en <= din[0];", "parity_en <= din[1];")'

# ---- interrupts ----
mutate "lowest level wins" $F '
s = s.replace("for (int l = 1; l <= 7; l++)", "for (int l = 7; l >= 1; l--)")'
mutate "level 7 lost" $F '
s = s.replace("for (int l = 1; l <= 7; l++)", "for (int l = 1; l <= 6; l++)")'

mut_done
