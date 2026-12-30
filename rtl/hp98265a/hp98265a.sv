// hp98265a.sv - the HP 98265A SCSI interface's DIO registers, around its
// Fujitsu MB87030 SPC (the SPC itself is retrochips' mb87030, in the
// machine, as the 98644's UART is beside hp340_dca).
//
// The DIO Bus Specification (5955-7669, 4.3) defines the two registers
// every DIO card has: register 1 reads the ID and a write to it resets the
// card; register 3 reads IE (D7), IR (D6) and the interrupt level (D5..4:
// 00 = 3 .. 11 = 6), and a write sets IE. The 98265A's own (NetBSD
// hp98265reg.h, read for names): D3..0 of register 3 are the DMA controls
// (DMA32, DMAIN, DE1, DE0), register 5 (WRAP) drives REQ, ACK, BSY, MSG,
// C/D and I/O onto the cable for the loopback test, register 7 (HCONF)
// reads the configuration switches (D7 termination power, D6..5 sync,
// D4 differential, D3 parity, D2..0 the card's SCSI address inverted), and
// the SPC's sixteen registers are at odd addresses from +0x21 (A4..1 = the
// SPC's A3..0). The boot ROM (BOOTROM Rev. C1) reports ID 0x07 as
// "HP98265 (SCSI S 32)", 0x27 as S 16, 0x47 and 0x67 as the differential
// versions (its strings at 0x... in doc/hp98265a.md).
//
// DMA: register 3 D1 and D0 (DE1, DE0) connect the SPC's DREQ to the
// 98620's channel 1 or 0 and its acknowledge back to the SPC's DACK.
//
// UNVERIFIED (MAME, hp98265a.cpp): the ID 0x07 a real card answers, HCONF
// 0x88 (termination power, parity, address 7), select code 14 and level 4
// as the switches leave the factory, a WRAP read returning the SCSI data
// lines, and every register repeating through the 64 KiB.
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module hp98265a #(
    parameter logic [7:0] ID    = 8'h07,     // single-ended, 32-bit DMA
    parameter logic [1:0] LEVEL = 2'd1,      // the switch: 1 = level 4
    parameter logic [7:0] HCONF = 8'h88      // TP, parity, SCSI address 7
) (
    input  var logic        clk,
    input  var logic        rst,

    input  var logic        cs,             // the glue's select (the select code)
    input  var logic [15:1] a,
    input  var logic        rw,
    input  var logic        lds,
    input  var logic [7:0]  din,
    output var logic [7:0]  dout,
    output var logic        dtack,

    // the SPC (mb87030): one clock a register access
    output var logic        s_rd,
    output var logic        s_wr,
    output var logic [3:0]  s_a,
    input  var logic [7:0]  s_dout,
    input  var logic        s_intr,
    output var logic        s_hrst,         // the card reset: the SPC's /RST
    input  var logic [7:0]  scsi_db,        // the data lines, asserted = 1

    // WRAP's drivers on the cable: REQ ACK BSY MSG C/D I/O (1 = asserted)
    output var logic [5:0]  wrap,
    output var logic [3:0]  dma,            // DMA32 DMAIN DE1 DE0

    // the DMA lines to the 98620: the SPC's DREQ goes out as DMAR0 or DMAR1
    // as register 3 enables (DE0, DE1), and the controller's DMACK0 or
    // DMACK1 from an enabled channel is the SPC's DACK (UNVERIFIED, MAME:
    // hp98265a.cpp update_dma and dmack_*_in). DMA32 and DMAIN are kept for
    // the driver and steer nothing: the data moves a byte per DACK.
    input  var logic        s_dreq,
    output var logic        s_dack,
    output var logic [1:0]  dmar,
    input  var logic [1:0]  dmack,

    output var logic        irq             // at level LEVEL + 3
);
    logic cs_q;
    always_ff @(posedge clk) cs_q <= rst ? 1'b0 : cs;
    wire go  = cs && !cs_q;
    wire spc = a[5];
    assign dtack = go;
    assign s_a   = a[4:1];
    assign s_rd  = go && spc && lds && rw;
    assign s_wr  = go && spc && lds && !rw;

    logic       ie;
    logic [7:0] wrap_q;
    wire w1 = go && !spc && !rw && lds && a[4:1] == 4'd0;
    wire w3 = go && !spc && !rw && lds && a[4:1] == 4'd1;
    wire w5 = go && !spc && !rw && lds && a[4:1] == 4'd2;
    always_ff @(posedge clk)
        if (rst || w1) begin
            ie <= 1'b0; dma <= 4'd0; wrap_q <= 8'd0;
        end else begin
            if (w3) begin ie <= din[7]; dma <= din[3:0]; end
            if (w5) wrap_q <= din;
        end
    assign s_hrst = rst || w1;
    assign wrap   = {wrap_q[7], wrap_q[6], wrap_q[3], wrap_q[2], wrap_q[1], wrap_q[0]};

    always_comb begin
        dout = 8'hFF;
        if (spc) dout = s_dout;
        else unique case (a[4:1])
            4'd0: dout = ID;
            4'd1: dout = {ie, s_intr, LEVEL, dma};
            4'd2: dout = scsi_db;
            4'd3: dout = HCONF;
            default: dout = 8'hFF;
        endcase
    end
    assign dmar   = {dma[1] && s_dreq, dma[0] && s_dreq};
    assign s_dack = (dmack[1] && dma[1]) || (dmack[0] && dma[0]);
    assign irq = ie && s_intr;
    wire _unused = &{1'b0, a[15:6], din[6:4], wrap_q[5:4]};
endmodule

`default_nettype wire
