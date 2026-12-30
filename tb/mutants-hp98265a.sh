#!/usr/bin/env bash
# mutants-hp98265a.sh - put 98265A register defects back; tb_hp98265a must
# fail on each.
#
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh

MUT_TOP=hp98265a
MUT_TB=tb/tb_hp98265a.cpp
MUT_SRC="hp98265a/hp98265a.sv"
MUT_INC="hp98265a"
F=hp98265a/hp98265a.sv
mut_init

mutate "the ID with the 16-bit DMA bit" $F '
s = s.replace("parameter logic [7:0] ID    = 8\x27h07,", "parameter logic [7:0] ID    = 8\x27h27,")'
mutate "level 3 instead of 4" $F '
s = s.replace("parameter logic [1:0] LEVEL = 2\x27d1,", "parameter logic [1:0] LEVEL = 2\x27d0,")'
mutate "IR from IE" $F '
s = s.replace("4\x27d1: dout = {ie, s_intr, LEVEL, dma};", "4\x27d1: dout = {ie, ie, LEVEL, dma};")'
mutate "interrupt without IE" $F '
s = s.replace("assign irq = ie && s_intr;", "assign irq = s_intr;")'
mutate "card reset keeps IE" $F '
s = s.replace("ie <= 1\x27b0; dma <= 4\x27d0; wrap_q <= 8\x27d0;", "dma <= 4\x27d0; wrap_q <= 8\x27d0;")'
mutate "no SPC reset on register 1" $F '
s = s.replace("assign s_hrst = rst || w1;", "assign s_hrst = rst;")'
mutate "SPC address off by one" $F '
s = s.replace("assign s_a   = a[4:1];", "assign s_a   = a[5:2];")'
mutate "SPC strobed on every clock of a cycle" $F '
s = s.replace("assign s_rd  = go && spc && lds && rw;", "assign s_rd  = cs && spc && lds && rw;")'
mutate "SPC strobed on even bytes" $F '
s = s.replace("assign s_rd  = go && spc && lds && rw;", "assign s_rd  = go && spc && rw;")'
mutate "SPC at +0x10" $F '
s = s.replace("wire spc = a[5];", "wire spc = a[4];")'
mutate "WRAP bits in the wrong order" $F '
s = s.replace("assign wrap   = {wrap_q[7], wrap_q[6], wrap_q[3], wrap_q[2], wrap_q[1], wrap_q[0]};", "assign wrap   = {wrap_q[6], wrap_q[7], wrap_q[3], wrap_q[2], wrap_q[1], wrap_q[0]};")'
mutate "HCONF not read" $F '
s = s.replace("4\x27d3: dout = HCONF;", "4\x27d3: dout = 8\x27hFF;")'
mutate "DMA bits not stored" $F '
s = s.replace("if (w3) begin ie <= din[7]; dma <= din[3:0]; end", "if (w3) ie <= din[7];")'

mutate "DMAR0 without DE0" $F '
s = s.replace("assign dmar   = {dma[1] && s_dreq, dma[0] && s_dreq};", "assign dmar   = {dma[1] && s_dreq, s_dreq};")'
mutate "DMAR1 without DE1" $F '
s = s.replace("assign dmar   = {dma[1] && s_dreq, dma[0] && s_dreq};", "assign dmar   = {s_dreq, dma[0] && s_dreq};")'
mutate "DMAR channels swapped" $F '
s = s.replace("assign dmar   = {dma[1] && s_dreq, dma[0] && s_dreq};", "assign dmar   = {dma[0] && s_dreq, dma[1] && s_dreq};")'
mutate "DMAR without DREQ" $F '
s = s.replace("assign dmar   = {dma[1] && s_dreq, dma[0] && s_dreq};", "assign dmar   = {dma[1], dma[0]};")'
mutate "DACK from the wrong channel" $F '
s = s.replace("(dmack[1] && dma[1]) || (dmack[0] && dma[0])", "(dmack[1] && dma[0]) || (dmack[0] && dma[1])")'
mutate "DACK without the enable" $F '
s = s.replace("(dmack[1] && dma[1]) || (dmack[0] && dma[0])", "dmack[1] || dmack[0]")'
mutate "DACK only from channel 0" $F '
s = s.replace("(dmack[1] && dma[1]) || (dmack[0] && dma[0])", "(dmack[0] && dma[0])")'
mutate "DACK only from channel 1" $F '
s = s.replace("(dmack[1] && dma[1]) || (dmack[0] && dma[0])", "(dmack[1] && dma[1])")'

mut_done
