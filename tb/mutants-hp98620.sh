#!/usr/bin/env bash
# mutants-hp98620.sh - put 98620 defects back; tb_hp98620 must fail on each.
#
# SPDX-License-Identifier: GPL-2.0-or-later
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. tb/mutlib.sh

MUT_TOP=hp98620
MUT_TB=tb/tb_hp98620.cpp
MUT_SRC="hp98620/hp98620.sv"
MUT_INC="hp98620"
F=hp98620/hp98620.sv
mut_init

R() { # R NAME OLD NEW : replace one string, which must be there
    mutate "$1" $F "
s = s.replace(\"\"\"$2\"\"\", \"\"\"$3\"\"\")"
}

R "ID low word wrong" "16\x27h3230" "16\x27h3231"
R "revision byte not C" "16\x27h4330" "16\x27h4230"
R "address high not written" "if (w_ah) r_addr" "if (1\x27b0 && w_ah) r_addr"
R "address low not written" "if (w_al) r_addr" "if (1\x27b0 && w_al) r_addr"
R "count high not written" "if (w_th) r_tc" "if (1\x27b0 && w_th) r_tc"
R "count low not written" "if (w_tl) r_tc" "if (1\x27b0 && w_tl) r_tc"
R "B count keeps the upper half" "{16\x27d0, merge(r_tc[ch][15:0], din, wm)}" "{r_tc[ch][31:16], merge(r_tc[ch][15:0], din, wm)}"
R "B count not written" "if (w_cnt) r_tc" "if (1\x27b0 && w_cnt) r_tc"
R "native command arms without START" "(w_ctln && uds && din[15])" "w_ctln"
R "native command never arms" "(w_ctln && uds && din[15])" "1\x27b0"
R "B command does not arm" "arm     = w_ctlb ||" "arm     = 1\x27b0 ||"
R "byte lanes swapped" "wire [15:0] wm = {{8{uds}}, {8{lds}}};" "wire [15:0] wm = {{8{lds}}, {8{uds}}};"
R "clear read does not clear INT" "if (r_clr) begin r_int[ch] <= 1\x27b0; r_armed[ch] <= 1\x27b0; end" "if (r_clr) begin r_armed[ch] <= 1\x27b0; end"
R "clear read does not disarm" "if (r_clr) begin r_int[ch] <= 1\x27b0; r_armed[ch] <= 1\x27b0; end" "if (r_clr) begin r_int[ch] <= 1\x27b0; end"
R "clear on the wrong register" "wire r_clr  = rd && blk && !nat && w == 3\x27d0;" "wire r_clr  = rd && blk && !nat && w == 3\x27d1;"
R "WORD is one byte" "lw ? 3\x27d4 : wd ? 3\x27d2 : 3\x27d1" "lw ? 3\x27d4 : wd ? 3\x27d1 : 3\x27d1"
R "LWORD is two bytes" "lw ? 3\x27d4 : wd ? 3\x27d2 : 3\x27d1" "lw ? 3\x27d2 : wd ? 3\x27d2 : 3\x27d1"
R "count steps by two" "r_tc[c]  <= r_tc[c] - 32\x27d1;" "r_tc[c]  <= r_tc[c] - 32\x27d2;"
R "the last byte one too soon" "(r_tc[c] == 32\x27d0);" "(r_tc[c] == 32\x27d1);"
R "OUT address does not count" "r_addr[c] <= r_addr[c] + 32\x27(s);     // the unit is done" ""
R "IN address does not count" "r_addr[c] <= r_addr[c] + 32\x27(s);
                        st <= fin" "st <= fin"
R "address counts by one" "r_addr[c] <= r_addr[c] + 32\x27(s);
                        st <= fin" "r_addr[c] <= r_addr[c] + 32\x27d1;
                        st <= fin"
R "longword beats at word alignment" "r_addr[c][1:0] == 2\x27b00 && rem_ge4" "!r_addr[c][0] && rem_ge4"
R "beat bigger than what is left" "r_addr[c][1:0] == 2\x27b00 && rem_ge4" "r_addr[c][1:0] == 2\x27b00"
R "word beats at odd addresses" "!r_addr[c][0] && rem_ge2" "1\x27b1"
R "OUT bytes in the wrong order" "wire [2:0] bidx = s - 3\x27d1 - bi;" "wire [2:0] bidx = bi;"
R "IN bytes in the wrong order" "dbuf <= {dbuf[23:0], dk_din};" "dbuf <= {dk_din, dbuf[31:8]};"
R "OUT also shifts in" "if (!c_out) dbuf <= {dbuf[23:0], dk_din};" "dbuf <= {dbuf[23:0], dk_din};"
R "longword beat sized as a word" "(s == 3\x27d4) ? 2\x27b10 :" "(s == 3\x27d4) ? 2\x27b01 :"
R "IN never writes" "assign m_we    = (st == S_WR);" "assign m_we    = 1\x27b0;"
R "a read error is ignored" "S_RD: if (m_ack) begin
                    if (m_err)" "S_RD: if (m_ack) begin
                    if (1\x27b0)"
R "a write error is ignored" "S_WR: if (m_ack) begin
                    if (m_err)" "S_WR: if (m_ack) begin
                    if (1\x27b0)"
R "INT without IE" "if (r_ctl[c][0]) r_int[c] <= 1\x27b1;" "r_int[c] <= 1\x27b1;"
R "interrupt without IE" "if (r_int[i] && r_ctl[i][0])" "if (r_int[i])"
R "level off by one" "3\x27(l - 3)" "3\x27(l - 2)"
R "ACK given although the card withdrew" "wire d_now = (st == S_DACK) && dmar[c] && r_armed[c];" "wire d_now = (st == S_DACK) && r_armed[c];"
R "a withdrawn request still counts" "else if (!dmar[c]) st <= c_out ? S_PUT : S_GET;     // the card withdrew" ""
R "IN never finishes" "st <= fin ? S_END : S_IDLE;" "st <= S_IDLE;"
R "OUT never finishes" "if (last_byte)  st <= S_END;" "if (1\x27b0)  st <= S_END;"
R "decode reaches +0x400" "a[15:10] == 6\x27d0" "a[15:11] == 5\x27d0"
R "decode answers +0x210" "a[9:4] == 6\x27h20) begin blk = 1\x27b1; nat = 1\x27b1; ch = 1\x27b1; w = a[3:1]; end" "a[9:5] == 5\x27h10) begin blk = 1\x27b1; nat = 1\x27b1; ch = 1\x27b1; w = a[3:1]; end"
R "reads not driven only on reads" "assign dout_oe = cs && rw && hit;" "assign dout_oe = cs && hit;"
R "channel 1 answers channel 0's native registers" "else if (a[9:4] == 6\x27h10) begin blk = 1\x27b1; nat = 1\x27b1; ch = 1\x27b0;" "else if (a[9:4] == 6\x27h10) begin blk = 1\x27b1; nat = 1\x27b1; ch = 1\x27b1;"
R "the other channel never served" "c    <= (go0 && go1) ? last : go1;" "c    <= 1\x27b0;"
R "a unit at the wrong address" "assign m_addr  = r_addr[c];" "assign m_addr  = r_addr[c] + 32\x27d1;"
R "a count of more than a unit reads as the last" "wire         tc_nz   = r_tc[c] != 32\x27d0;" "wire         tc_nz   = 1\x27b0;"

R "command not stored" "if (w_ctlb || w_ctln) r_ctl[ch] <= ctl_new;" "if (1\x27b0) r_ctl[ch] <= ctl_new;"
R "the unimplemented control bits are stored" "merge(r_ctl[ch], din, wm) & 16\x27h47FF" "merge(r_ctl[ch], din, wm) & 16\x27hFF7F"
R "RERUN not stored" "merge(r_ctl[ch], din, wm) & 16\x27h47FF" "merge(r_ctl[ch], din, wm) & 16\x27h07FF"
R "bit 7 not stored (the ROM test)" "merge(r_ctl[ch], din, wm) & 16\x27h47FF" "merge(r_ctl[ch], din, wm) & 16\x27h477F"
R "BLKSIZ is only bit 8" "tsz_of(|r_ctl[c][10:8], r_ctl[c][1])" "tsz_of(r_ctl[c][8], r_ctl[c][1])"
R "BLKSIZ is only bit 8 when arming" "tsz_of(|ctl_new[10:8], ctl_new[1])" "tsz_of(ctl_new[8], ctl_new[1])"
R "arming keeps INT" "                r_int[ch]   <= 1\x27b0;
                r_err[ch]   <= 2\x27d0;
" "                r_err[ch]   <= 2\x27d0;
"
R "arming keeps the error code" "                r_int[ch]   <= 1\x27b0;
                r_err[ch]   <= 2\x27d0;
" "                r_int[ch]   <= 1\x27b0;
"
R "a bus error leaves no error code" "if (errq) r_err[c] <= 2\x27d3;" ""
R "a bus error is code 2" "if (errq) r_err[c] <= 2\x27d3;" "if (errq) r_err[c] <= 2\x27d2;"
R "the native error code in the wrong place" "{12\x27d0, r_err[ch], r_int[ch], r_armed[ch]}" "{11\x27d0, r_err[ch], 1\x27b0, r_int[ch], r_armed[ch]}"
R "the 98620B status has BERR and HALT swapped" "r_err[ch] == 2\x27d3, r_err[ch] == 2\x27d2" "r_err[ch] == 2\x27d2, r_err[ch] == 2\x27d3"
R "status INT bit moved" "{12\x27d0, r_err[ch], r_int[ch], r_armed[ch]}" "{12\x27d0, r_err[ch], r_armed[ch], r_int[ch]}"
R "ARMED not in the status" "{12\x27d0, r_err[ch], r_int[ch], r_armed[ch]}" "{12\x27d0, r_err[ch], r_int[ch], 1\x27b0}"
R "the general control at +0x14" "wire w_gc   = wr && idblk && a[3:1] == 3\x27d4;" "wire w_gc   = wr && idblk && a[3:1] == 3\x27d2;"
R "the general control reads elsewhere" "3\x27d4:    dout = {gc_test, 11\x27d0, gc[3:0]};" "3\x27d2:    dout = {gc_test, 11\x27d0, gc[3:0]};"
R "reset swaps the channels" "if (lds && din[4 + i]) begin" "if (lds && din[5 - i]) begin"
R "no reset of channel 1" "for (int i = 0; i < 2; i++)
                    if (lds && din[4 + i]) begin" "for (int i = 0; i < 1; i++)
                    if (lds && din[4 + i]) begin"
R "a reset leaves the control register" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0;"
R "a reset leaves INT" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;" "r_armed[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;"
R "a reset leaves the error code" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_ctl[i] <= \x270;"
R "a reset leaves the channel armed" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;" "r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;"
R "a reset clears the address" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270;" "r_armed[i] <= 1\x27b0; r_int[i] <= 1\x27b0; r_err[i] <= 2\x27d0; r_ctl[i] <= \x270; r_addr[i] <= \x270;"
R "BR and BT survive a reset" "if (lds) gc <= (din[5:4] != 2\x27b00) ? 4\x27d0 : din[3:0];" "if (lds) gc <= din[3:0];"
R "BR and BT are not stored" "if (lds) gc <= (din[5:4] != 2\x27b00) ? 4\x27d0 : din[3:0];" ""
R "TEST not stored" "if (uds) gc_test <= din[15];" ""

mut_done
