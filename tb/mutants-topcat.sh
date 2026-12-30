#!/usr/bin/env bash
# mutants-topcat.sh - put display card defects back; tb_topcat must fail
# on each.
#
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh

MUT_TOP=topcat
MUT_TB=tb/tb_topcat.cpp
MUT_SRC="topcat/topcat.sv"
MUT_INC="topcat"
MUT_TOP_PARAMS="-GROM_FILE=\"$PWD/tb/topcat_test.hex\" -GFBW=64 -GFBH=16 -GHACT=64 -GHTOT=80 -GVACT=8 -GVTOT=12 -GHSYNC_AT=68 -GHSYNC_W=4 -GVSYNC_AT=9 -GVSYNC_W=1"
F=topcat/topcat.sv
mut_init

# ---- decode and the ID ROM ----
mutate "ROM indexed by A12..0" $F '
s = s.replace("wire [7:0] rom_q = rom[a[13:1]];", "wire [7:0] rom_q = rom[{1\x27b0, a[12:1]}];")'
mutate "register 1 reads 0x39, not the ROM" $F '
s = s.replace(": {8\x27hFF, rom[0]};", ": {8\x27hFF, 8\x27h39};")'
mutate "Topcat space to 0x567FFF" $F '
s = s.replace("wire in_tc  = a[23:16] == 8\x27h56 && a[15:13] == 3\x27b010;", "wire in_tc  = a[23:16] == 8\x27h56 && a[15:14] == 2\x27b01;")'
mutate "0x566000 and up not acknowledged" $F '
s = s.replace("wire reg_ack = go_reg && (in_lo || in_rom || in_tc || in_none);", "wire reg_ack = go_reg && (in_lo || in_rom || in_tc);")'
mutate "0x566000 and up read 0xFFFF" $F '
s = s.replace("if (in_none) rq = 16\x27h0000;", "if (in_none) rq = 16\x27hFFFF;")'
mutate "frame buffer at 0x300000" $F '
s = s.replace("wire in_fb  = a[23:20] == 4\x27h2;", "wire in_fb  = a[23:20] == 4\x27h3;")'
mutate "registers 1 and 3 also at 0x560004" $F '
s = s.replace("wire in_lo  = a[23:16] == 8\x27h56 && a[15:2] == 14\x27d0;", "wire in_lo  = a[23:16] == 8\x27h56 && a[15:3] == 13\x27d0;")'

# ---- the interrupt register ----
mutate "soft reset leaves IE" $F '
s = s.replace("if (!a[1]) begin ie <= 1\x27b0; lvl <= 3\x27d0; end", "if (!a[1]) begin lvl <= 3\x27d0; end")'
mutate "level from D6..4" $F '
s = s.replace("else begin ie <= din[7]; lvl <= din[5:3]; end", "else begin ie <= din[7]; lvl <= din[6:4]; end")'
mutate "request not shown in D6" $F '
s = s.replace("{8\x27hFF, ie, vt_pend || mv_pend, lvl, 3\x27b000}", "{8\x27hFF, ie, 1\x27b0, lvl, 3\x27b000}")'
mutate "interrupt not gated by IE" $F '
s = s.replace("if (ie && ir && lvl != 3\x27d0) irq[lvl] = 1\x27b1;", "if (ir && lvl != 3\x27d0) irq[lvl] = 1\x27b1;")'
mutate "interrupt on level + 1" $F '
s = s.replace("if (ie && ir && lvl != 3\x27d0) irq[lvl] = 1\x27b1;", "if (ie && ir && lvl != 3\x27d0) irq[lvl + 1\x27b1] = 1\x27b1;")'

# ---- the frame buffer ----
mutate "pixel from D1" $F '
s = s.replace("a_wd = rule(prr[3:0], second ? din[0] : din[8], a_q);", "a_wd = rule(prr[3:0], second ? din[1] : din[9], a_q);")'
mutate "even byte is the right pixel" $F '
s = s.replace("pa <= uds ? cpu_pa0 : cpu_pa0 + 1\x27b1;", "pa <= uds ? cpu_pa0 + 1\x27b1 : cpu_pa0;")'
mutate "unused planes read 1" $F '
s = s.replace("rbuf_hi <= {7\x27d0, a_q && ren[0]};", "rbuf_hi <= {7\x27h7F, a_q && ren[0]};")
s = s.replace("(rd_pend && !rd_second) ? {7\x27d0, a_q && ren[0]}", "(rd_pend && !rd_second) ? {7\x27h7F, a_q && ren[0]}")'
mutate "ren ignored" $F '
s = s.replace("{7\x27d0, a_q && ren[0]}", "{7\x27d0, a_q}")'
mutate "wen ignored" $F '
s = s.replace("a_we = wen[0] && fben[0];", "a_we = fben[0];")'
mutate "fben ignored" $F '
s = s.replace("a_we = wen[0] && fben[0];", "a_we = wen[0];")'
mutate "word write takes one pixel" $F '
s = s.replace("                    if (!second && lds) begin\n                        second <= 1\x27b1; pa <= pa + 1\x27b1;\n                        as_s <= no_dst(prr[3:0]) ? A_WR : A_RD;\n                    end else as_s <= A_DONE;", "                    as_s <= A_DONE;")'
mutate "rule index not inverted" $F '
s = s.replace("        return r[{!s, !d}];", "        return r[{s, d}];")'
mutate "a write never reads its destination" $F '
s = s.replace("as_s <= rw ? A_RD : (no_dst(prr[3:0]) ? A_WR : A_RD);", "as_s <= rw ? A_RD : A_WR;")'

# ---- the raster ----
mutate "nblank ignored" $F '
s = s.replace("assign pixel = de && b_q && nblank[0];", "assign pixel = de && b_q;")'
mutate "a line one pixel longer" $F '
s = s.replace("wire h_last = h == ($bits(h))\x27(HTOT - 1);", "wire h_last = h == ($bits(h))\x27(HTOT);")'
mutate "scanout row stride from HACT" $F '
s = s.replace("wire [AW-1:0] b_addr = AW\x27(v) * AW\x27(FBW) + AW\x27(h);", "wire [AW-1:0] b_addr = AW\x27(v) * AW\x27(HACT + 1) + AW\x27(h);")'
mutate "de one line short" $F '
s = s.replace("de    <= h < ($bits(h))\x27(HACT) && v < ($bits(v))\x27(VACT);", "de    <= h < ($bits(h))\x27(HACT) && v < ($bits(v))\x27(VACT - 1);")'
mutate "hsync a pixel late" $F '
s = s.replace("hsync <= h >= ($bits(h))\x27(HSYNC_AT) && h < ($bits(h))\x27(HSYNC_AT + HSYNC_W);", "hsync <= h > ($bits(h))\x27(HSYNC_AT) && h <= ($bits(h))\x27(HSYNC_AT + HSYNC_W);")'
mutate "vsync two lines" $F '
s = s.replace("v < ($bits(v))\x27(VSYNC_AT + VSYNC_W);", "v <= ($bits(v))\x27(VSYNC_AT + VSYNC_W);")'
mutate "vblank reads 0" $F '
s = s.replace("12\x27h020: rq = {7\x27d0, in_vb, 8\x27h00};", "12\x27h020: rq = 16\x27h0000;")'

# ---- the window mover ----
mutate "0x409C does not read the busy planes" $F '
s = s.replace("12\x27h022, 12\x27h04E: rq = {busy, 8\x27h00};", "12\x27h022: rq = {busy, 8\x27h00};")'
mutate "mover never busy" $F '
s = s.replace("12\x27h022, 12\x27h04E: rq = {busy, 8\x27h00};", "12\x27h022, 12\x27h04E: rq = 16\x27h0000;")'
mutate "mover one pixel short a line" $F '
s = s.replace("if (mx + 1\x27b1 != ww) begin", "if (mx + 16\x27d2 < ww) begin")'
mutate "mover one line short" $F '
s = s.replace("else if (my + 1\x27b1 != wh) begin", "else if (my + 16\x27d2 < wh) begin")'
mutate "mover always forwards" $F '
s = s.replace("mrev <= (dy > sy) || (dy == sy && dx > sx);", "mrev <= 1\x27b0;")'
mutate "mover always backwards" $F '
s = s.replace("mrev <= (dy > sy) || (dy == sy && dx > sx);", "mrev <= 1\x27b1;")'
mutate "mover rule from prr" $F '
s = s.replace("a_wd = rule(wmrr[3:0], m_src_now,", "a_wd = rule(prr[3:0], m_src_now,")'
mutate "mover never reads its destination" $F '
s = s.replace("as_s <= no_dst(wmrr[3:0]) ? M_PUT : M_DST;", "as_s <= M_PUT;")
s = s.replace("rule(wmrr[3:0], m_src_now, no_dst(wmrr[3:0]) ? 1\x27b0 : a_q)", "rule(wmrr[3:0], m_src_now, 1\x27b0)")'
mutate "wmrr on D15..8" $F '
s = s.replace("12\x27h077: if (lds && wen[0]) wmrr <= din[7:0];", "12\x27h077: if (hi && wen[0]) wmrr <= din[15:8];")'
mutate "move end does not interrupt" $F '
s = s.replace("                        busy <= \x270; as_s <= A_IDLE;\n                        if (mv_req[0]) mv_pend <= 1\x27b1;", "                        busy <= \x270; as_s <= A_IDLE;")'
mutate "move request not cleared by its write" $F '
s = s.replace("if (rwr && ro == 12\x27h026) mv_pend <= 1\x27b0;", "")'
mutate "vblank does not interrupt" $F '
s = s.replace("if (vb_start && vtr_req[0]) vt_pend <= 1\x27b1;", "if (1\x27b0) vt_pend <= 1\x27b1;")'

# ---- the rule registers, per plane ----
mutate "wmrr written whatever wen says" $F '
s = s.replace("if (lds && wen[0]) wmrr <= din[7:0];", "if (lds) wmrr <= din[7:0];")'
mutate "prr written whatever wen says" $F '
s = s.replace("if (hi && wen[0])  prr  <= din[15:8];", "if (hi)  prr  <= din[15:8];")'

# ---- reset ----
mutate "nblank survives a reset" $F '
s = s.replace("vtr_req <= \x270; mv_req <= \x270; nblank <= \x270;", "vtr_req <= \x270; mv_req <= \x270;")'

mut_done
