// hp340_glue.sv - the HP 9000/340 CPU board's glue: the decode of the
// internal I/O space and the DIO select codes, the bus error timer, the
// self-test LEDs, the coprocessor control register, the parity control
// register and the interrupt priority encoder.
//
// One DIO bus cycle at a time ("a piece": what the 68030's dynamic bus
// sizing makes of an access to a 16-bit port). `as` is held for the whole
// cycle; the glue says which device it selects, answers its own registers
// on the first clock, and ends a cycle nothing acknowledges with a bus
// error when the timer runs out. The map (doc/hp340.md "Memory map" has
// the source of every row):
//
//   0x00000000-0x0001FFFF  boot ROM: reads are the board's memory (`rom`);
//                          a write is the LED latch (D7..0)
//   0x00200000-0x002FFFFF  frame buffer of the display at 0x560000 (`tc`)
//   0x00420000-0x0042FFFF  the 8042 HP-HIL controller (`hil`)
//   0x00470000-0x0047FFFF  the built-in HP-IB (`hpib`)
//   0x00560000-0x0056FFFF  the internal display: ID ROM, registers (`tc`)
//   0x00500000-0x0050FFFF  the 98620 DMA controller (`dma`; its registers
//                          are 0x500000-0x50020F, UNVERIFIED: MAME)
//   0x005B0000-0x005BFFFF  parity control (write), parity error (read)
//   0x005F4000-0x005F7FFF  coprocessor control, 16 bytes repeated
//   0x005F8000-0x005FBFFF  the MC6840 timer (`ptm`)
//   0x00600000-0x007FFFFF  DIO select codes 0-31, 64 KiB each; select
//                          code 9 is the built-in RS-232 (`dca`)
//   0x01000000-0x1FFFFFFF  DIO-II select codes 132-255, 4 MiB each
//   everything else        nothing (main RAM is the board's, at the top)
//
// Anything not listed, and every select code with no card, is not
// selected and ends in the bus error timer, as an empty DIO slot does.
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module hp340_glue #(
    // clocks a cycle may wait for its acknowledge before the bus error.
    // The Model 310's DIO controller times out after 5.6 us (Model 310
    // Processor Board doc p.9); the 340's figure is UNVERIFIED.
    parameter int unsigned BUS_TIMEOUT = 93
) (
    input  var logic        clk,
    input  var logic        rst,

    // the DIO cycle
    input  var logic        as,        // held for the cycle
    input  var logic [31:1] a,
    input  var logic        rw,        // 1 = read
    input  var logic        uds,       // D15..8, the even byte
    input  var logic        lds,       // D7..0, the odd byte
    input  var logic [15:0] din,
    input  var logic        dtack,     // a device below acknowledged

    // what the address selects
    output var logic        rom,       // a ROM read: the board's memory
    output var logic        tc,        // display: ID ROM, registers, frame buffer
    output var logic        hil,
    output var logic        hpib,
    output var logic        ptm,
    output var logic        dca,
    output var logic        dma,       // the 98620 DMA controller (0x500000)
    output var logic [7:0]  sc,        // the DIO select code (0-31, 132-255)
    output var logic        dio,       // ... and the address is a select code's

    // the glue's own registers answer here
    output var logic [15:0] dout,
    output var logic        dout_oe,
    output var logic        ack,       // the glue ends the cycle (its own register)
    output var logic        berr,      // ... with a bus error

    // what the registers drive
    output var logic [7:0]  led,       // the LED latch as written (0 = lit)
    output var logic        parity_en,
    output var logic [127:0] cpctl,    // the coprocessor control bytes

    input  var logic        parity_err,  // a parity error is pending
    input  var logic [7:1]  irq,       // the interrupt request lines, level n
    output var logic [2:0]  ipl        // to the 68030, the highest level asserted
);
    // ---- the decode ------------------------------------------------------
    wire lo24  = a[31:24] == 8'h00;
    wire in_rom    = a[31:17] == 15'd0;
    wire in_fb     = lo24 && a[23:20] == 4'h2;
    wire in_hil    = lo24 && a[23:16] == 8'h42;
    wire in_hpib   = lo24 && a[23:16] == 8'h47;
    wire in_disp   = lo24 && a[23:16] == 8'h56;
    wire in_dma    = lo24 && a[23:16] == 8'h50;
    wire in_parity = lo24 && a[23:16] == 8'h5B;
    wire in_cpctl  = lo24 && a[23:14] == 10'b0101_1111_01;   // 5F4000-5F7FFF
    wire in_ptm    = lo24 && a[23:14] == 10'b0101_1111_10;   // 5F8000-5FBFFF
    wire in_dio1   = lo24 && a[23:21] == 3'b011;             // 600000-7FFFFF
    wire in_dio2   = a[31:29] == 3'b000 && a[28:24] != 5'd0; // 01000000-1FFFFFFF

    always_comb begin
        sc  = 8'd0;
        dio = 1'b0;
        if (in_dio1) begin
            sc = {3'b000, a[20:16]};
            dio = 1'b1;
        end else if (in_dio2) begin
            sc = 8'd128 + {1'b0, a[28:22]};      // 0x01000000 is select code 132
            dio = 1'b1;
        end
    end

    assign rom  = as && in_rom && rw;
    assign tc   = as && (in_fb || in_disp);
    assign hil  = as && in_hil;
    assign hpib = as && in_hpib;
    assign ptm  = as && in_ptm;
    assign dma  = as && in_dma;
    assign dca  = as && in_dio1 && a[20:16] == 5'd9;

    // ---- the glue's registers -------------------------------------------
    //
    // The LED latch: a write anywhere in the ROM's space, the odd byte.
    // The coprocessor control register: sixteen bytes that read back what
    // was written (what each bit does is UNVERIFIED: doc/hp340.md).
    // Parity control: D0 enables checking, D1 forces odd parity (310 doc
    // p.14); a read is a bus error unless an error is pending, when it
    // completes and its data mean nothing.
    logic first;                          // the cycle's first clock
    logic as_q;
    always_ff @(posedge clk) as_q <= rst ? 1'b0 : as;
    assign first = as && !as_q;

    wire led_wr  = first && in_rom && !rw && lds;
    wire cp_acc  = first && in_cpctl;
    wire par_acc = first && in_parity;

    logic [7:0] cp [16];
    logic       par_odd;
    always_ff @(posedge clk) begin
        if (rst) begin
            led <= 8'hFF;
            parity_en <= 1'b0;
            par_odd <= 1'b0;
            for (int i = 0; i < 16; i++) cp[i] <= 8'h00;
        end else begin
            if (led_wr) led <= din[7:0];
            if (cp_acc && !rw) begin
                if (uds) cp[{a[3:1], 1'b0}] <= din[15:8];
                if (lds) cp[{a[3:1], 1'b1}] <= din[7:0];
            end
            if (par_acc && !rw && lds) begin
                parity_en <= din[0];
                par_odd   <= din[1];
            end
        end
    end
    for (genvar i = 0; i < 16; i++) begin : g_cp
        assign cpctl[8 * i +: 8] = cp[i];
    end
    // address bits no register here decodes (the 16 KiB blocks repeat)
    wire _unused = &{1'b0, par_odd, a[13:4]};

    assign dout    = in_cpctl ? {cp[{a[3:1], 1'b0}], cp[{a[3:1], 1'b1}]} : 16'hFFFF;
    assign dout_oe = as && rw && in_cpctl;

    // ---- the bus error timer --------------------------------------------
    localparam int TW = $clog2(BUS_TIMEOUT + 1);
    logic [TW-1:0] tmo;
    always_ff @(posedge clk)
        if (rst || !as || dtack || ack) tmo <= '0;
        else if (tmo != TW'(BUS_TIMEOUT)) tmo <= tmo + 1'b1;

    wire own = (in_rom && !rw) || in_cpctl || (in_parity && (!rw || parity_err));
    always_comb begin
        ack  = first && own;
        berr = as && !dtack && !ack && tmo == TW'(BUS_TIMEOUT);
    end

    // ---- interrupts: the highest level asserted ---------------------------
    always_comb begin
        ipl = 3'd0;
        for (int l = 1; l <= 7; l++)
            if (irq[l]) ipl = 3'(l);
    end
endmodule

`default_nettype wire
