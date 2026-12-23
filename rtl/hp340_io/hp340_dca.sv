// hp340_dca.sv - the HP 9000/340's built-in RS-232: the DIO registers an
// HP 98644 card has around its INS8250 (the UART itself is retrochips'
// ns16550, in the machine).
//
// Model 340 Service Manual (98571-90030) p.50: "almost identical to the HP
// 98644A", select code 9 fixed, interrupt level 5 fixed, the REM switch
// is the ID register's remote bit, MEN sets the modem inputs to their
// default (all ones); "two external registers" besides the UART's, all
// multiple-mapped within the select code's 64 KiB. The DIO Bus
// Specification (5955-7669, 4.3) defines the two: register 1 reads the
// ID and a write to it resets the card; register 3 reads IE (D7), IR (D6)
// and the level (D5..4: 00 = 3 .. 11 = 6) and a write sets IE. The ID is
// 0x42 (NetBSD diodevs, Linux dio.h: DCA1; 0xC2 with the remote bit) --
// the boot ROM reports the card as an HP98644 with it, as a 98626 with
// 0x02 (doc/hp340.md). The UART's registers are at odd addresses from
// +0x11 (A3..1 = the 8250's A2..0; Linux 8250_hp300.c, NetBSD dcareg.h).
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module hp340_dca (
    input  var logic        clk,
    input  var logic        rst,
    input  var logic        rem,            // the REM switch: a remote console

    input  var logic        cs,             // the glue's select (select code 9)
    input  var logic [15:1] a,
    input  var logic        rw,
    input  var logic        lds,
    input  var logic [7:0]  din,
    output var logic [7:0]  dout,
    output var logic        dtack,

    // the UART
    output var logic        u_cs,           // one clock: a UART access
    output var logic [2:0]  u_addr,
    input  var logic [7:0]  u_dout,
    input  var logic        u_intr,
    output var logic        u_rst,          // the card reset (register 1 written)

    output var logic        irq5
);
    logic cs_q;
    always_ff @(posedge clk) cs_q <= rst ? 1'b0 : cs;
    wire go   = cs && !cs_q;
    wire uart = a[4];
    assign dtack  = go;
    assign u_cs   = go && uart && lds;
    assign u_addr = a[3:1];

    logic ie;
    wire w1 = go && !uart && !rw && lds && a[3:1] == 3'd0;
    wire w3 = go && !uart && !rw && lds && a[3:1] == 3'd1;
    always_ff @(posedge clk)
        if (rst || w1) ie <= 1'b0;
        else if (w3) ie <= din[7];
    assign u_rst = w1;

    always_comb begin
        dout = 8'hFF;
        if (uart) dout = u_dout;
        else unique case (a[3:1])
            3'd0: dout = {rem, 7'h42};
            3'd1: dout = {ie, u_intr, 2'b10, 4'b0000};
            default: dout = 8'hFF;
        endcase
    end
    assign irq5 = ie && u_intr;
    // (the UART takes din itself; this block only reads D7)
    wire _unused = &{1'b0, a[15:5], din[6:0]};
endmodule

`default_nettype wire
