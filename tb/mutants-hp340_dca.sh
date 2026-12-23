#!/usr/bin/env bash
# mutants-hp340_dca.sh - RS-232 DIO register defects; tb_hp340_dca must fail.
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh
MUT_TOP=hp340_dca
MUT_TB=tb/tb_hp340_dca.cpp
MUT_SRC="hp340_io/hp340_dca.sv"
MUT_INC="hp340_io"
F=hp340_io/hp340_dca.sv
mut_init
mutate "ID 0x02 (a 98626)" $F '
s = s.replace("3\x27d0: dout = {rem, 7\x27h42};", "3\x27d0: dout = {rem, 7\x27h02};")'
mutate "remote bit ignored" $F '
s = s.replace("3\x27d0: dout = {rem, 7\x27h42};", "3\x27d0: dout = {1\x27b0, 7\x27h42};")'
mutate "level 6" $F '
s = s.replace("3\x27d1: dout = {ie, u_intr, 2\x27b10, 4\x27b0000};", "3\x27d1: dout = {ie, u_intr, 2\x27b11, 4\x27b0000};")'
mutate "IR not shown" $F '
s = s.replace("3\x27d1: dout = {ie, u_intr, 2\x27b10, 4\x27b0000};", "3\x27d1: dout = {ie, 1\x27b0, 2\x27b10, 4\x27b0000};")'
mutate "IE from D6" $F '
s = s.replace("else if (w3) ie <= din[7];", "else if (w3) ie <= din[6];")'
mutate "interrupt not gated by IE" $F '
s = s.replace("assign irq5 = ie && u_intr;", "assign irq5 = u_intr;")'
mutate "card reset leaves IE" $F '
s = s.replace("if (rst || w1) ie <= 1\x27b0;", "if (rst) ie <= 1\x27b0;")'
mutate "no UART reset" $F '
s = s.replace("assign u_rst = w1;", "assign u_rst = 1\x27b0;")'
mutate "UART at +0x01" $F '
s = s.replace("wire uart = a[4];", "wire uart = a[3];")'
mutate "UART strobed on even bytes" $F '
s = s.replace("assign u_cs   = go && uart && lds;", "assign u_cs   = go && uart;")'
mutate "UART register from A4..2" $F '
s = s.replace("assign u_addr = a[3:1];", "assign u_addr = {a[3:2], 1\x27b0};")'
mutate "UART strobed every clock of the cycle" $F '
s = s.replace("assign u_cs   = go && uart && lds;", "assign u_cs   = cs && uart && lds;")'
mut_done
