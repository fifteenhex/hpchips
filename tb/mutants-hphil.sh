#!/usr/bin/env bash
# mutants-hphil.sh - put keyboard controller defects back; tb_hphil must
# fail on each.
#
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh

MUT_TOP=hphil
MUT_TB=tb/tb_hphil.cpp
MUT_SRC="hphil/hphil.sv"
MUT_INC="hphil"
MUT_TOP_PARAMS="-GSELFTEST_CLKS=50 -GBUSY_CLKS=4"
F=hphil/hphil.sv
mut_init

mutate "self-test report 0x8F" $F '
s = s.replace("push_kind = 8\x27h70; push_byte = 8\x27h8E;", "push_kind = 8\x27h70; push_byte = 8\x27h8F;")'
mutate "self-test of kind 4" $F '
s = s.replace("push_kind = 8\x27h70; push_byte = 8\x27h8E;", "push_kind = 8\x27h40; push_byte = 8\x27h8E;")'
mutate "no self-test report" $F '
s = s.replace("if (st_pending && st_n == \x270) begin", "if (1\x27b0) begin")'
mutate "status forgets the kind after a read" $F '
s = s.replace(": kind[7:4], 2\x27b00,", ": 4\x27h0, 2\x27b00,")'
mutate "data ready on bit 1" $F '
s = s.replace("2\x27b00, busy_n != \x270, q_n != \x270}", "2\x27b00, q_n != \x270, busy_n != \x270}")'
mutate "never busy" $F '
s = s.replace("if (wcmd || wdat) busy_n <= ($bits(busy_n))\x27(BUSY_CLKS);", "")'
mutate "data and command swapped" $F '
s = s.replace("wire wcmd = go && !rw &&  a1;", "wire wcmd = go && !rw && !a1;")
s = s.replace("wire wdat = go && !rw && !a1;", "wire wdat = go && !rw &&  a1;")'
mutate "language 0x17 (UK)" $F '
s = s.replace("8\x27h12: begin push = 1\x27b1; push_byte = LANG; end", "8\x27h12: begin push = 1\x27b1; push_byte = 8\x27h17; end")'
mutate "0x11 unanswered" $F '
s = s.replace("8\x27h11: begin push = 1\x27b1; push_byte = CONFIG; end", "")'
mutate "READKBDSADR answers 0" $F '
s = s.replace("8\x27hF9: begin push = 1\x27b1; push_byte = 8\x27h01; end", "8\x27hF9: begin push = 1\x27b1; push_byte = 8\x27h00; end")'
mutate "loop control not kept" $F '
s = s.replace("8\x27hEB: lpctrl <= din;", "")'
mutate "answer of kind 5" $F '
s = s.replace("push = 1\x27b0; push_kind = 8\x27h40;", "push = 1\x27b0; push_kind = 8\x27h50;")'
mutate "INTON ignored" $F '
s = s.replace("8\x27h5C: inton <= 1\x27b1;", "")'
mutate "INTOFF ignored" $F '
s = s.replace("8\x27h5D: inton <= 1\x27b0;", "")'
mutate "interrupt while nothing waits" $F '
s = s.replace("assign irq1     = inton && q_n != \x270;", "assign irq1     = inton;")'
mutate "CNMT ignored" $F '
s = s.replace("8\x27hB2: nmi_q <= 1\x27b0;", "")'
mutate "queue pops the tail" $F '
s = s.replace("q_kind[i] <= q_kind[i + 1];", "q_kind[i] <= q_kind[i];")
s = s.replace("q_byte[i] <= q_byte[i + 1];", "q_byte[i] <= q_byte[i];")'
mutate "queue of seven" $F '
s = s.replace("localparam int QN = 8;", "localparam int QN = 7;")'
mutate "host push not refused when full" $F '
s = s.replace("!(st_pending && st_n == \x270) && !wcmd && q_n != 4\x27(QN);", "!(st_pending && st_n == \x270) && !wcmd;")'
mutate "host push wins over an answer" $F '
s = s.replace("        end else if (h_push) begin", "        end\n        if (h_push) begin")'
mutate "tone bytes swapped" $F '
s = s.replace("if (tone_n == 3\x27d0) tone[7:0] <= din;", "if (tone_n == 3\x27d0) tone[15:8] <= din;")
s = s.replace("else if (tone_n == 3\x27d1) tone[15:8] <= din;", "else if (tone_n == 3\x27d1) tone[7:0] <= din;")'
mutate "RTC pointer from the high nibble" $F '
s = s.replace("8\x27hE0: rtc_ptr <= din[3:0];", "8\x27hE0: rtc_ptr <= din[7:4];")'
mutate "WRITEREG value from the low nibble" $F '
s = s.replace("rtc_d[rtc_wval[3:0]] <= rtc_wval[7:4];", "rtc_d[rtc_wval[3:0]] <= rtc_wval[3:0];")'
mutate "READREG reads register 0" $F '
s = s.replace("push_byte = {4\x27h0, rtc_ptr < 4\x27d13 ? rtc_d[rtc_ptr] : 4\x27h0};", "push_byte = {4\x27h0, rtc_d[0]};")'
mutate "reset leaves interrupts on" $F '
s = s.replace("inton <= 1\x27b0; nmi_q <= 1\x27b0; cmd <= 8\x27h00;", "nmi_q <= 1\x27b0; cmd <= 8\x27h00;")'

mut_done
