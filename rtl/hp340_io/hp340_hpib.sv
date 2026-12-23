// hp340_hpib.sv - the HP 9000/340's built-in HP-IB: the registers around
// its TMS9914A (the controller itself is a catalogue part, in the
// machine), and the keyboard NMI bit that shares them.
//
// Model 310 Processor Board document (A-98561-66512-9, "G) HP-IB", p.19-21;
// the Model 340 Service Manual p.51 says the 340's is "much like" it, with
// the same two parallel poll registers):
//
//   +1  read: the ID. UNVERIFIED: 0x80 is MAME's (human_interface.cpp)
//   +3  read: D7 1, D6 INT (an un-serviced level 3 request from the
//       TMS9914A), D0 DE; write: DE (DMA on channel 0)
//   +5  read only: D7 1, D6 AC (the TMS9914A's controller-in-charge pin,
//       low when it is in charge), D2 KBD NMI (the keyboard controller is
//       asserting level 7), D0 SYS (the system controller switch)
//   +7  parallel poll status: D7 IE, D6 IR; writing D6 = 0 clears IR
//   +9  parallel poll mask: a 1 watches HP-IB data line DIOn+1 (HD7 = DIO8)
//   +0x11..+0x1F (odd): the TMS9914A's eight registers (A3..1 = RS2..0)
//
// The figure's constant bits ("bits in registers 3 and 5 which return a 0
// or 1 as shown") are partly illegible in the scan: D7 = 1 in both is
// what the boot ROM tests (0x578: (reg 3 & 0xC1) == 0x80). Interrupt
// level 3 is INT, or a parallel poll response with IE set (p.21: a 1 on a
// watched data line while the HP-IB is in parallel poll).
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module hp340_hpib (
    input  var logic        clk,
    input  var logic        rst,
    input  var logic        sys,            // the SC switch: system controller

    input  var logic        cs,
    input  var logic [15:1] a,
    input  var logic        rw,
    input  var logic        lds,
    input  var logic [7:0]  din,
    output var logic [7:0]  dout,
    output var logic        dtack,

    // the TMS9914A
    output var logic        c_cs,           // one clock: a controller access
    output var logic [2:0]  c_rs,
    input  var logic [7:0]  c_dout,
    input  var logic        c_int,          // its /INT, asserted
    input  var logic        c_cic,          // it is controller in charge (AC low)
    input  var logic        ppoll,          // the bus is in a parallel poll
    input  var logic [7:0]  dio,            // the HP-IB data lines, DIO8..1, 1 = asserted
    output var logic        de,             // DMA enabled, channel 0

    input  var logic        kbd_nmi,

    output var logic        irq3
);
    logic cs_q;
    always_ff @(posedge clk) cs_q <= rst ? 1'b0 : cs;
    wire go   = cs && !cs_q;
    wire chip = a[4];
    assign dtack = go;
    assign c_cs  = go && chip && lds;
    assign c_rs  = a[3:1];

    logic pp_ie, pp_ir;
    logic [7:0] pp_mask;
    wire wr = go && !chip && !rw && lds;
    always_ff @(posedge clk)
        if (rst) begin
            de <= 1'b0; pp_ie <= 1'b0; pp_ir <= 1'b0; pp_mask <= 8'h00;
        end else begin
            if (wr && a[3:1] == 3'd1) de <= din[0];
            if (wr && a[3:1] == 3'd3) begin
                pp_ie <= din[7];
                if (!din[6]) pp_ir <= 1'b0;
            end
            if (wr && a[3:1] == 3'd4) pp_mask <= din;
            if (pp_ie && ppoll && (dio & pp_mask) != 8'h00) pp_ir <= 1'b1;
        end

    always_comb begin
        dout = 8'hFF;
        if (chip) dout = c_dout;
        else unique case (a[3:1])
            3'd0: dout = 8'h80;
            3'd1: dout = {1'b1, c_int, 5'b00000, de};
            3'd2: dout = {1'b1, !c_cic, 3'b000, kbd_nmi, 1'b0, sys};
            3'd3: dout = {pp_ie, pp_ir, 6'b000000};
            3'd4: dout = pp_mask;
            default: dout = 8'hFF;
        endcase
    end
    assign irq3 = c_int || (pp_ie && pp_ir);
    wire _unused = &{1'b0, a[15:5]};
endmodule

`default_nettype wire
