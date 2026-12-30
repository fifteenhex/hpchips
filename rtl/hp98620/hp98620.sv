// hp98620.sv - the HP 98620 DMA controller: two channels that move bytes
// between a DIO card's data port and main memory, the 340's "1TQ4-0401"
// (a 98620C: 32-bit address and count, byte, word and longword transfers).
// It sits at 0x500000 and also answers with the 98620B's registers, which
// the 98620C includes for software that only knows the older card.
//
// SOURCES. HP's own design note for the chip, "Bobcat_32_DMA.txt"
// (/workspace/files/hp300-refs/specs/: two mails of 28-29 Jan 1986, written
// BEFORE the part was frozen) gives the 98620C's registers: the general
// registers at 0x500010 (the ID words at +0, +2, +4 and +6, the general
// control at 0x500018: BR D1..0, BT D3..2, RESET0 D4, RESET1 D5, TEST D15,
// and the test command at 0x50001A), the channels at 0x500100 and 0x500200
// (address high and low, count high and low, control, status) and what each
// bit means. NetBSD's hp300 dma.c and dmareg.h and MAME's hp98620.cpp (read
// for what software expects; nothing copied) give the 98620B's registers,
// the ID bytes, the units the count is in, and how the drivers use all of it.
// Facts only they give are UNVERIFIED (NetBSD/MAME).
//
// REGISTERS (words on the 16-bit DIO port; channel 1's are +8 / +0x100)
//
//   98620C general (the note)
//     +0x10  ID word:  bytes '2' '0' (MAME)   +0x12  'C' '0' (NetBSD: byte
//            2 of the four is the revision, 'C'); +0x14, +0x16: the division,
//            mask revision and date code, which no source gives: they read 0
//     +0x18  general control: BR D1..0 and BT D3..2 (stored, no effect: the
//            bandwidth and the burst wait), TEST D15 (stored); D4 / D5 reset
//            channel 0 / 1 and clear themselves: the channel's status and
//            control registers go to zero and BR and BT to their defaults,
//            its address and count stay
//     +0x1A  test command: reads 0
//   98620C channel (+0x100, +0x200)
//     +0x00 address high  +0x02 address low  (a counter: it counts up as
//            bytes move)
//     +0x04 count high    +0x06 count low   (transfers less one; counts
//            down, and reads all ones when the transfer has finished)
//     +0x08  control: D0 INT enable, D1 W/B' (word), D2 O/I' (OUT: memory
//            to the card), D3 PRI, D6..4 INT LEVEL less 3, D7 (stored: the
//            boot ROM's register test needs it, the note says not
//            implemented), D10..8 BLKSIZ (not zero: block transfers, a
//            longword for the memory), D14 RERUN (stored, no effect), D15
//            START: not stored, arms the channel and clears INT and the
//            error code; D13..11 are not implemented and read 0
//     +0x0A  status: D0 ARM, D1 INT, D3..2 error code (00 none, 01 operation
//            timing error, 10 software halt, 11 bus error)
//   98620B (the compatible registers, UNVERIFIED NetBSD/MAME)
//     +0x00  write: address high      read: clears the channel (INT and
//            ARM), returns 0 (DMA_CLEAR reads the 32-bit address register)
//     +0x02  address low (read: the address counter)
//     +0x04  count (16 bits, the upper half becomes 0)
//     +0x06  write: command, ARMS the channel     read: status, with HALT
//            in D3 and BERR in D4 (NetBSD's names)
//
// THE TRANSFER. A transfer is count+1 units of 1, 2 or 4 bytes (UNVERIFIED
// NetBSD/MAME: they count units, the note's draft says bytes); the card asks
// for each byte with `dmar` and the controller answers with a one-clock
// `dmack` and the byte on `dk_dout` (OUT: memory to the card) or from
// `dk_din` (IN, sampled in that clock). The card side is bytes whatever the
// unit; the memory side is the biggest naturally aligned access the unit,
// the address and the bytes left allow, as one beat of the master port
// (smol68k's external master port: size-coded, right-justified big-endian
// data, `m_req` held until a one-clock `m_ack`, dropped between accesses).
// An error from the port ends the transfer with the error code 11. When the
// last byte has moved the channel disarms and, with INT enabled, INT is set
// and the interrupt line at the programmed level is raised until the channel
// is cleared (a B read of +0x00 / +0x08, or a reset) or armed again.
//
// UNVERIFIED (NetBSD/MAME): the ID words, units in the count, INT set only
// with the enable (the note says so too), the 98620B's registers and status
// bits, the answer of the gaps (zero, no bus error), byte-wise card
// transfers inside a longword. GAPS: RERUN, the operation timing error (a
// control change while armed), block-mode bus protocol (a block is a longword
// unit here), the bandwidth and burst controls, PRI (the two channels share
// the engine in turn), ALIGN, the 98620B's own limits, and the arbitration
// with the CPU (the port is a crossbar master, not a bus request).
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module hp98620 (
    input  var logic        clk,
    input  var logic        rst,

    // the DIO register port (one cycle: cs held, dtack in the first clock)
    input  var logic        cs,
    input  var logic [15:1] a,
    input  var logic        rw,             // 1 = read
    input  var logic        uds,
    input  var logic        lds,
    input  var logic [15:0] din,
    output var logic [15:0] dout,
    output var logic        dout_oe,
    output var logic        dtack,

    // the channels' card side
    input  var logic [1:0]  dmar,           // the card asks for a byte
    output var logic [1:0]  dmack,          // one clock: the byte moves now
    output var logic [7:0]  dk_dout,        // OUT: the byte for the card
    input  var logic [7:0]  dk_din,         // IN: the card's byte

    // the bus master (smol68k external master port)
    output var logic        m_req,
    output var logic        m_we,
    output var logic [1:0]  m_size,         // 00 byte 01 word 10 long
    output var logic [31:0] m_addr,
    output var logic [31:0] m_wdata,        // right-justified
    input  var logic        m_ack,
    input  var logic [31:0] m_rdata,
    input  var logic        m_err,

    output var logic [7:1]  irq             // level n asserted
);
    // ---- the register decode ------------------------------------------
    logic cs_q;
    always_ff @(posedge clk) cs_q <= rst ? 1'b0 : cs;
    wire go = cs && !cs_q;

    logic       blk, nat, ch;
    logic [2:0] w;
    always_comb begin
        blk = 1'b0; nat = 1'b0; ch = 1'b0; w = 3'd0;
        if (a[9:4] == 6'h00) begin blk = 1'b1; ch = a[3]; w = {1'b0, a[2:1]}; end
        else if (a[9:4] == 6'h10) begin blk = 1'b1; nat = 1'b1; ch = 1'b0; w = a[3:1]; end
        else if (a[9:4] == 6'h20) begin blk = 1'b1; nat = 1'b1; ch = 1'b1; w = a[3:1]; end
    end
    wire idblk = a[9:4] == 6'h01;
    wire hit   = a[15:10] == 6'd0 && (blk || idblk);
    assign dtack = go && hit;

    wire [15:0] wm = {{8{uds}}, {8{lds}}};
    wire wr = go && hit && !rw;
    wire rd = go && hit && rw;
    wire w_ah   = wr && blk && w == 3'd0;
    wire w_al   = wr && blk && w == 3'd1;
    wire w_th   = wr && nat && w == 3'd2;
    wire w_tl   = wr && nat && w == 3'd3;
    wire w_cnt  = wr && !nat && blk && w == 3'd2;
    wire w_ctlb = wr && !nat && blk && w == 3'd3;
    wire w_ctln = wr && nat && w == 3'd4;
    wire w_gc   = wr && idblk && a[3:1] == 3'd4;
    wire r_clr  = rd && blk && !nat && w == 3'd0;

    // ---- the channels --------------------------------------------------
    logic [31:0] r_addr [2];
    logic [31:0] r_tc   [2];
    logic [2:0]  r_sub  [2];                // bytes left in this unit
    logic [15:0] r_ctl  [2];
    logic        r_armed [2], r_int [2];
    logic [1:0]  r_err  [2];                // the status register's error code

    function automatic logic [2:0] tsz_of(input logic lw, input logic wd);
        tsz_of = lw ? 3'd4 : wd ? 3'd2 : 3'd1;
    endfunction

    // ---- the engine ----------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE, S_SET, S_RD, S_PUT, S_GET, S_DACK, S_WR, S_END
    } st_e;
    st_e         st;
    logic        c;                         // the channel being served
    logic        last;                      // the channel served before
    logic [2:0]  s;                         // this unit's access size
    logic [2:0]  bi;                        // bytes of the unit moved
    logic [31:0] dbuf;
    logic        fin;                       // the last byte of the transfer moved
    logic        errq;                      // the end is an error
    logic [3:0]  gc;                        // general control: BR (1:0), BT (3:2)
    logic        gc_test;                   // ... and TEST (15)

    wire         c_out = r_ctl[c][2];
    wire [2:0]   c_tsz = tsz_of(|r_ctl[c][10:8], r_ctl[c][1]);
    // bytes left in the transfer = count * unit + sub: at least 4 (or 2) when
    // the count is not zero (the unit is then 4 or 2 bytes with a byte to go)
    // or, with the count zero, when the unit has that many left
    wire         tc_nz   = r_tc[c] != 32'd0;
    wire         rem_ge4 = tc_nz || r_sub[c] >= 3'd4;
    wire         rem_ge2 = tc_nz || r_sub[c] >= 3'd2;
    logic [2:0]  pick;
    always_comb begin
        if (c_tsz >= 3'd4 && r_addr[c][1:0] == 2'b00 && rem_ge4) pick = 3'd4;
        else if (c_tsz >= 3'd2 && !r_addr[c][0] && rem_ge2)      pick = 3'd2;
        else                                                     pick = 3'd1;
    end

    wire go0 = r_armed[0] && dmar[0];
    wire go1 = r_armed[1] && dmar[1];

    wire d_now = (st == S_DACK) && dmar[c] && r_armed[c];
    assign dmack[0] = d_now && !c;
    assign dmack[1] = d_now &&  c;
    // the byte for the card: byte bi of the unit, the first at the top
    wire [2:0] bidx = s - 3'd1 - bi;
    assign dk_dout = 8'(dbuf >> {bidx, 3'b000});

    assign m_req   = (st == S_RD) || (st == S_WR);
    assign m_we    = (st == S_WR);
    assign m_size  = (s == 3'd4) ? 2'b10 : (s == 3'd2) ? 2'b01 : 2'b00;
    assign m_addr  = r_addr[c];
    assign m_wdata = dbuf;

    // the last byte of the transfer is being moved
    wire last_byte = (r_sub[c] == 3'd1) && (r_tc[c] == 32'd0);
    wire unit_done = (bi + 3'd1 == s);

    function automatic logic [15:0] merge(input logic [15:0] o, input logic [15:0] n,
                                          input logic [15:0] m);
        merge = (o & ~m) | (n & m);
    endfunction
    // the control register: INT, W/B', O/I', PRI, INT LEVEL (6:0), BLKSIZ (10:8)
    // and RERUN (14) are there; START (15) is not stored. D7 the note calls not
    // implemented, but the boot ROM's register test (0x12164, mask 0x06FF)
    // writes and reads it back, so it is kept; D13..11 are not
    wire [15:0] ctl_new = merge(r_ctl[ch], din, wm) & 16'h47FF;
    wire        arm     = w_ctlb || (w_ctln && uds && din[15]);

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE; c <= 1'b0; last <= 1'b1; s <= 3'd1; bi <= 3'd0;
            dbuf <= '0; fin <= 1'b0; errq <= 1'b0;
            for (int i = 0; i < 2; i++) begin
                r_addr[i] <= '0; r_tc[i] <= '0; r_sub[i] <= 3'd1; r_ctl[i] <= '0;
                r_armed[i] <= 1'b0; r_int[i] <= 1'b0; r_err[i] <= 2'd0;
            end
            gc <= 4'd0; gc_test <= 1'b0;
        end else begin
            // ---- the engine ------------------------------------------
            unique case (st)
                S_IDLE: if (go0 || go1) begin
                    c    <= (go0 && go1) ? last : go1;
                    last <= (go0 && go1) ? !last : go1;
                    st   <= S_SET;
                end
                S_SET: begin
                    if (!r_armed[c]) st <= S_IDLE;
                    else begin
                        s <= pick; bi <= 3'd0; dbuf <= '0;
                        st <= c_out ? S_RD : S_GET;
                    end
                end
                S_RD: if (m_ack) begin
                    if (m_err) begin errq <= 1'b1; st <= S_END; end
                    else begin dbuf <= m_rdata; st <= S_PUT; end
                end
                S_PUT, S_GET: begin
                    if (!r_armed[c]) st <= S_IDLE;
                    else if (dmar[c]) st <= S_DACK;
                end
                S_DACK: begin
                    if (!r_armed[c]) st <= S_IDLE;
                    else if (!dmar[c]) st <= c_out ? S_PUT : S_GET;     // the card withdrew
                    else begin
                        if (!c_out) dbuf <= {dbuf[23:0], dk_din};
                        bi <= bi + 3'd1;
                        if (r_sub[c] == 3'd1) begin
                            r_tc[c]  <= r_tc[c] - 32'd1;
                            r_sub[c] <= c_tsz;
                        end else r_sub[c] <= r_sub[c] - 3'd1;
                        fin <= last_byte;
                        if (unit_done) begin
                            if (!c_out)         st <= S_WR;
                            else begin
                                r_addr[c] <= r_addr[c] + 32'(s);     // the unit is done
                                if (last_byte)  st <= S_END;
                                else            st <= S_IDLE;
                            end
                        end else st <= c_out ? S_PUT : S_GET;
                    end
                end
                S_WR: if (m_ack) begin
                    if (m_err) begin errq <= 1'b1; st <= S_END; end
                    else begin
                        r_addr[c] <= r_addr[c] + 32'(s);
                        st <= fin ? S_END : S_IDLE;
                    end
                end
                S_END: begin
                    if (r_armed[c]) begin
                        r_armed[c] <= 1'b0;
                        if (errq) r_err[c] <= 2'd3;                  // bus error
                        if (r_ctl[c][0]) r_int[c] <= 1'b1;
                    end
                    errq <= 1'b0; fin <= 1'b0;
                    st <= S_IDLE;
                end
                default: st <= S_IDLE;
            endcase

            // ---- the CPU's side (wins over the engine's counters) -----
            if (w_ah) r_addr[ch][31:16] <= merge(r_addr[ch][31:16], din, wm);
            if (w_al) r_addr[ch][15:0]  <= merge(r_addr[ch][15:0],  din, wm);
            if (w_th) r_tc[ch][31:16]   <= merge(r_tc[ch][31:16],   din, wm);
            if (w_tl) r_tc[ch][15:0]    <= merge(r_tc[ch][15:0],    din, wm);
            if (w_cnt) r_tc[ch]         <= {16'd0, merge(r_tc[ch][15:0], din, wm)};
            if (w_ctlb || w_ctln) r_ctl[ch] <= ctl_new;
            if (arm) begin
                r_sub[ch]   <= tsz_of(|ctl_new[10:8], ctl_new[1]);
                r_armed[ch] <= 1'b1;
                r_int[ch]   <= 1'b0;
                r_err[ch]   <= 2'd0;
            end
            if (r_clr) begin r_int[ch] <= 1'b0; r_armed[ch] <= 1'b0; end
            if (w_gc) begin
                // RESET0 / RESET1 (self-clearing): the channel's status and
                // control registers go to zero, its address and count stay,
                // and the bandwidth and burst fields go to their defaults
                for (int i = 0; i < 2; i++)
                    if (lds && din[4 + i]) begin
                        r_armed[i] <= 1'b0; r_int[i] <= 1'b0; r_err[i] <= 2'd0; r_ctl[i] <= '0;
                    end
                if (lds) gc <= (din[5:4] != 2'b00) ? 4'd0 : din[3:0];
                if (uds) gc_test <= din[15];
            end
        end
    end

    // ---- the registers' read side ------------------------------------------
    // the status: the 98620C's has the error code in D3..2 (00 none, 01
    // operation timing error, 10 software halt, 11 bus error); the 98620B's
    // (NetBSD's names) has HALT in D3 and BERR in D4
    wire [15:0] stat_n = {12'd0, r_err[ch], r_int[ch], r_armed[ch]};
    wire [15:0] stat_b = {11'd0, r_err[ch] == 2'd3, r_err[ch] == 2'd2, 1'b0, r_int[ch], r_armed[ch]};
    always_comb begin
        dout = 16'h0000;
        if (idblk) begin
            unique case (a[3:1])
                3'd0:    dout = 16'h3230;
                3'd1:    dout = 16'h4330;
                3'd4:    dout = {gc_test, 11'd0, gc[3:0]};
                default: dout = 16'h0000;
            endcase
        end else if (!nat) begin
            unique case (w[1:0])
                2'd0:    dout = 16'h0000;
                2'd1:    dout = r_addr[ch][15:0];
                2'd2:    dout = r_tc[ch][15:0];
                default: dout = stat_b;
            endcase
        end else begin
            unique case (w)
                3'd0:    dout = r_addr[ch][31:16];
                3'd1:    dout = r_addr[ch][15:0];
                3'd2:    dout = r_tc[ch][31:16];
                3'd3:    dout = r_tc[ch][15:0];
                3'd4:    dout = r_ctl[ch];
                3'd5:    dout = stat_n;
                default: dout = 16'h0000;
            endcase
        end
    end
    assign dout_oe = cs && rw && hit;

    // ---- interrupts ------------------------------------------------------------
    always_comb begin
        irq = 7'd0;
        for (int i = 0; i < 2; i++)
            if (r_int[i] && r_ctl[i][0])
                for (int l = 3; l <= 7; l++)
                    if (r_ctl[i][6:4] == 3'(l - 3)) irq[l] = 1'b1;
    end

endmodule

`default_nettype wire
