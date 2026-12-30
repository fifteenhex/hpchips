// topcat.sv - an HP 98544-style monochrome display card: the Topcat
// display controller with one plane of 1024 x 1024 frame buffer, the
// card's display ID ROM and its ID and interrupt registers.
//
// THE CARD (Monochrome Display Card Theory of Operation, A-5958-4356-9,
// ch. 2): its address decode PLA selects
//
//   0x560000-0x560003  NLOREG: register 1 (read: the ID ROM's first byte;
//                      write: a soft reset) and register 3 (interrupts)
//   0x560004-0x563FFF  NHIROM: the display ID ROM (a 2764), odd bytes
//   0x564000-0x565FFF  NTC: the Topcat chip's registers
//   0x200000-0x2FFFFF  NFB: the frame buffer, one byte per pixel
//
// and acknowledges every access to its space, "whether or not valid data
// is returned" (2.2); the planes a card does not have read zero (2.1.5).
// Here `cs` is the glue's select for both windows and the card decodes
// the rest. 0x566000-0x56FFFF (a colour card's colour map, which this
// card has not) is acknowledged and nothing drives the bus: it reads 0
// here (UNVERIFIED; Linux's hpfb polls 0x566002 bit 2 on every card and
// would wait for ever on a 1).
//
// THE TOPCAT'S REGISTERS are UNVERIFIED in every detail: the Topcat ERS
// (A-1FH2-2001-7) is not on the VM. The offsets are the ones NetBSD
// (hp300/dev/topcatreg.h) and the 340 boot ROM use; a byte register sits
// at an even offset (D15..8):
//
//   0x4040 vblank (R)        bit 0: the raster is in vertical blank
//   0x4044 busy (R)          bit p: a window move is running on plane p
//   0x4048 vtrace_request    bit 0: interrupt at the start of vblank
//   0x404C move_request      bit 0: interrupt when a window move ends
//   0x4080 nblank            planes displayed
//   0x4088 wen               planes written
//   0x408C ren               planes read
//   0x4090 fben              frame buffer write enable
//   0x409C wmove (W)         start a window move on these planes
//   0x40EA prr               pixel replacement rule, CPU writes
//   0x40EE wmrr (D7..0)      window move replacement rule
//   0x40F2 source_x  0x40F6 source_y  0x40FA dest_x  0x40FE dest_y
//   0x4102 wwidth    0x4106 wheight   (16-bit)
//
// A REPLACEMENT RULE r combines source s and destination d into
// r[{!s, !d}] -- the X11 GX codes NetBSD's RR_COPY (3), RR_XOR (6),
// RR_CLEAR (0), RR_COPYINVERTED (12) imply. Registers this model does not
// name read back what was written; nothing else is modelled (the cursor,
// blink, the alternate frame: gaps, doc/topcat.md).
//
// THE FRAME BUFFER is one memory with two ports: A for the CPU and the
// window mover (the mover holds it; a CPU access waits), B for the
// scanout. A CPU write reads the pixel first when the rule needs it.
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module topcat #(
    parameter string       ROM_FILE = "",
    parameter int unsigned FBW  = 1024,          // frame buffer width (pixels = bytes)
    parameter int unsigned FBH  = 1024,
    // the raster (one pixel per pix_en); UNVERIFIED: MAME's 98544 timing
    parameter int unsigned HACT = 1024, HTOT = 1408,
    parameter int unsigned VACT = 768,  VTOT = 795,
    parameter int unsigned HSYNC_AT = 1072, HSYNC_W = 112,
    parameter int unsigned VSYNC_AT = 771,  VSYNC_W = 3
) (
    input  var logic        clk,
    input  var logic        rst,            // the bus reset: a hard reset

    // the DIO cycle (the glue's `tc` select)
    input  var logic        cs,
    input  var logic [23:1] a,
    input  var logic        rw,
    input  var logic        uds,
    input  var logic        lds,
    input  var logic [15:0] din,
    output var logic [15:0] dout,
    output var logic        dout_oe,
    output var logic        dtack,          // one clock: the cycle is done

    output var logic [7:1]  irq,            // the level the interrupt register selects

    // the raster
    input  var logic        pix_en,
    output var logic        hsync,
    output var logic        vsync,
    output var logic        de,
    output var logic        pixel,          // 1 = lit

    // a host's look at the frame buffer (tests, screenshots)
    input  var logic [19:0] dbg_addr,
    output var logic        dbg_pixel
);
    localparam int unsigned FBN = FBW * FBH;
    localparam int AW = $clog2(FBN);

    // ---- the card's decode ------------------------------------------------
    wire in_fb  = a[23:20] == 4'h2;
    wire in_lo  = a[23:16] == 8'h56 && a[15:2] == 14'd0;
    wire in_rom = a[23:16] == 8'h56 && a[15:14] == 2'b00 && !in_lo;
    wire in_tc  = a[23:16] == 8'h56 && a[15:13] == 3'b010;

    // ---- the ID ROM ---------------------------------------------------------
    logic [7:0] rom [8192];
    initial begin
        for (int i = 0; i < 8192; i++) rom[i] = 8'hFF;
        if (ROM_FILE != "") $readmemh(ROM_FILE, rom);
    end
    wire [7:0] rom_q = rom[a[13:1]];

    // ---- registers ----------------------------------------------------------
    logic       ie;
    logic [2:0] lvl;
    logic [7:0] vtr_req, mv_req, nblank, wen, ren, fben, prr, wmrr;
    logic [15:0] sx, sy, dx, dy, ww, wh;
    logic [15:0] other [256];        // registers this model does not name
    logic       vt_pend, mv_pend;
    logic [7:0] busy;
    logic       in_vb;

    // a cycle is taken on its first clock (`go`); a frame buffer access
    // may take more, and waits for the window mover
    logic cs_q, done;
    always_ff @(posedge clk) cs_q <= rst ? 1'b0 : (cs && !done);
    wire go_reg = cs && !cs_q && !in_fb;

    wire [12:1] ro = a[12:1];        // register word within the Topcat
    wire rwr = go_reg && in_tc && !rw;
    wire hi  = uds;                  // a byte register's lane
    function automatic logic is_ro(input logic [12:1] r);
        return r == 12'h020 || r == 12'h022;           // 0x4040, 0x4044
    endfunction

    // the window mover's start
    logic       mv_start;
    logic [7:0] mv_planes;
    always_ff @(posedge clk) begin
        mv_start <= 1'b0;
        if (rst) begin
            ie <= 1'b0; lvl <= 3'd0;
            vtr_req <= '0; mv_req <= '0; nblank <= '0; wen <= '0; ren <= '0; fben <= '0;
            prr <= 8'h03; wmrr <= 8'h03;
            sx <= '0; sy <= '0; dx <= '0; dy <= '0; ww <= '0; wh <= '0;
            mv_planes <= '0;
            for (int i = 0; i < 256; i++) other[i] <= '0;
        end else begin
            // register 1: a write is a soft reset (clears the interrupt
            // register, 3.1); register 3: IE D7, the level D5..3
            if (go_reg && in_lo && !rw && lds) begin
                if (!a[1]) begin ie <= 1'b0; lvl <= 3'd0; end
                else begin ie <= din[7]; lvl <= din[5:3]; end
            end
            if (rwr) begin
                unique case (ro)
                    12'h024: if (hi) vtr_req <= din[15:8];
                    12'h026: if (hi) mv_req  <= din[15:8];
                    12'h040: if (hi) nblank  <= din[15:8];
                    12'h044: if (hi) wen     <= din[15:8];
                    12'h046: if (hi) ren     <= din[15:8];
                    12'h048: if (hi) fben    <= din[15:8];
                    12'h04E: if (hi) begin mv_start <= 1'b1; mv_planes <= din[15:8]; end
                    // the rules are per plane, and a write reaches the
                    // planes wen enables (Linux hpfb_fillrect relies on
                    // it; UNVERIFIED)
                    12'h075: if (hi && wen[0])  prr  <= din[15:8];
                    12'h077: if (lds && wen[0]) wmrr <= din[7:0];
                    12'h079: sx <= din;
                    12'h07B: sy <= din;
                    12'h07D: dx <= din;
                    12'h07F: dy <= din;
                    12'h081: ww <= din;
                    12'h083: wh <= din;
                    default: if (!is_ro(ro)) other[ro[8:1]] <= din;
                endcase
            end
        end
    end

    // ---- the raster ---------------------------------------------------------
    logic [$clog2(HTOT)-1:0] h;
    logic [$clog2(VTOT)-1:0] v;
    wire h_last = h == ($bits(h))'(HTOT - 1);
    wire v_last = v == ($bits(v))'(VTOT - 1);
    always_ff @(posedge clk)
        if (rst) begin h <= '0; v <= '0; end
        else if (pix_en) begin
            h <= h_last ? '0 : h + 1'b1;
            if (h_last) v <= v_last ? '0 : v + 1'b1;
        end
    assign in_vb = v >= ($bits(v))'(VACT);
    wire vb_start = pix_en && h_last && v == ($bits(v))'(VACT - 1);

    // port B: on each pix_en the scanout reads the pixel the counters
    // name, and the outputs describe it until the next pix_en
    //
    // THE MEMORY IS WRITTEN AS A BLOCK RAM TEMPLATE: port A one address a
    // clock (a_addr, below), written or read, its data a clock later in
    // a_q; port B the raster's. An FPGA build makes it block RAM only so:
    // a third, combinational read (dbg_pixel, the testbench's) or two read
    // addresses on one port and synthesis builds it from LUTs, and a
    // million bits of LUT RAM is more than the part has.
    (* ram_style = "block" *) logic fb [FBN];
    logic b_q;
    wire [AW-1:0] b_addr = AW'(v) * AW'(FBW) + AW'(h);
    always_ff @(posedge clk)
        if (pix_en) b_q <= fb[b_addr];
    always_ff @(posedge clk)
        if (rst) begin
            de <= 1'b0; hsync <= 1'b0; vsync <= 1'b0;
        end else if (pix_en) begin
            de    <= h < ($bits(h))'(HACT) && v < ($bits(v))'(VACT);
            hsync <= h >= ($bits(h))'(HSYNC_AT) && h < ($bits(h))'(HSYNC_AT + HSYNC_W);
            vsync <= v >= ($bits(v))'(VSYNC_AT) && v < ($bits(v))'(VSYNC_AT + VSYNC_W);
        end
    assign pixel = de && b_q && nblank[0];
`ifdef SYNTHESIS
    assign dbg_pixel = 1'b0;
`else
    assign dbg_pixel = fb[AW'(dbg_addr)];
`endif

    // ---- port A: the CPU and the window mover -----------------------------
    //
    // The CPU's pixels: a word is two pixels (the even byte is the left
    // one), each written from its byte's D0 (D8 for the even byte).
    typedef enum logic [2:0] { A_IDLE, A_RD, A_WR, A_DONE, M_SRC, M_DST, M_PUT } ast_e;
    ast_e as_s;
    logic [AW-1:0] pa;               // the pixel in hand
    logic          second;           // the odd byte of a word access
    logic          p_src;           // the mover's source pixel, held
    logic          rd_pend, rd_second;  // a CPU read's pixel is in a_q
    // port A: one address a clock; read-first, the old pixel in a_q
    logic [AW-1:0] a_addr;
    logic          a_we, a_wd, a_q;
    logic [7:0]    rbuf_hi, rbuf_lo;

    function automatic logic rule(input logic [3:0] r, input logic s, input logic d);
        return r[{!s, !d}];
    endfunction
    // a rule whose result does not depend on the destination
    function automatic logic no_dst(input logic [3:0] r);
        return r[0] == r[1] && r[2] == r[3];
    endfunction
    // (a rule is four bits; the upper four of each register are stored only)
    wire _unused_rr = &{1'b0, prr[7:4], wmrr[7:4]};

    // the mover's walk
    logic [15:0] mx, my;
    logic        mrev;
    wire  [15:0] cur_sx = mrev ? sx + ww - 1'b1 - mx : sx + mx;
    wire  [15:0] cur_sy = mrev ? sy + wh - 1'b1 - my : sy + my;
    wire  [15:0] cur_dx = mrev ? dx + ww - 1'b1 - mx : dx + mx;
    wire  [15:0] cur_dy = mrev ? dy + wh - 1'b1 - my : dy + my;
    wire  [AW-1:0] m_saddr = AW'(cur_sy) * AW'(FBW) + AW'(cur_sx);
    wire  [AW-1:0] m_daddr = AW'(cur_dy) * AW'(FBW) + AW'(cur_dx);
    wire  m_on = mv_planes[0];       // the one plane this card has
    // (coordinates past the frame buffer wrap; their upper bits unused)
    wire  _unused_mv = &{1'b0, cur_sx, cur_sy, cur_dx, cur_dy, dbg_addr};

    wire fb_go = cs && in_fb && !cs_q && as_s == A_IDLE && busy == 8'd0;
    wire [AW-1:0] cpu_pa0 = AW'(a[19:1]) << 1;   // the even byte's pixel

    always_ff @(posedge clk) begin
        if (rst) begin
            as_s <= A_IDLE; busy <= '0; mv_pend <= 1'b0; vt_pend <= 1'b0;
            second <= 1'b0; rd_pend <= 1'b0; rd_second <= 1'b0;
            mx <= '0; my <= '0; mrev <= 1'b0;
        end else begin
            if (vb_start && vtr_req[0]) vt_pend <= 1'b1;
            else if (rwr && ro == 12'h024) vt_pend <= 1'b0;
            if (rwr && ro == 12'h026) mv_pend <= 1'b0;
            // a CPU read's pixel, a clock after its A_RD
            if (rd_pend) begin
                if (!rd_second) rbuf_hi <= {7'd0, a_q && ren[0]};
                else            rbuf_lo <= {7'd0, a_q && ren[0]};
                rd_pend <= 1'b0;
            end
            unique case (as_s)
                A_IDLE:
                    if (mv_start && ww != 0 && wh != 0) begin
                        busy <= mv_planes;
                        mx <= '0; my <= '0;
                        // copy backwards when the destination is below
                        // or to the right of the source on its line
                        mrev <= (dy > sy) || (dy == sy && dx > sx);
                        as_s <= m_on ? M_SRC : A_IDLE;
                        if (!m_on) begin busy <= '0; if (mv_req[0]) mv_pend <= 1'b1; end
                    end else if (fb_go) begin
                        second <= !uds;
                        pa <= uds ? cpu_pa0 : cpu_pa0 + 1'b1;
                        rbuf_hi <= 8'h00; rbuf_lo <= 8'h00;
                        as_s <= rw ? A_RD : (no_dst(prr[3:0]) ? A_WR : A_RD);
                    end
                A_RD: begin
                    // a read, or a write's destination: the pixel is in
                    // a_q from the next clock
                    if (rw) begin
                        rd_pend <= 1'b1; rd_second <= second;
                        if (!second && lds) begin second <= 1'b1; pa <= pa + 1'b1; end
                        else as_s <= A_DONE;
                    end else as_s <= A_WR;
                end
                A_WR: begin
                    // the write itself is port A's (a_we, below)
                    if (!second && lds) begin
                        second <= 1'b1; pa <= pa + 1'b1;
                        as_s <= no_dst(prr[3:0]) ? A_WR : A_RD;
                    end else as_s <= A_DONE;
                end
                A_DONE: as_s <= A_IDLE;
                M_SRC: as_s <= no_dst(wmrr[3:0]) ? M_PUT : M_DST;
                M_DST: begin p_src <= a_q; as_s <= M_PUT; end
                M_PUT: begin
                    if (mx + 1'b1 != ww) begin mx <= mx + 1'b1; as_s <= M_SRC; end
                    else if (my + 1'b1 != wh) begin mx <= '0; my <= my + 1'b1; as_s <= M_SRC; end
                    else begin
                        busy <= '0; as_s <= A_IDLE;
                        if (mv_req[0]) mv_pend <= 1'b1;
                    end
                end
                default: as_s <= A_IDLE;
            endcase
        end
    end

    // ---- port A -----------------------------------------------------------
    // A_WR's destination was read in the A_RD before it, and the mover's
    // in M_DST (its source, read in M_SRC, held in p_src): both are a_q.
    wire m_src_now = no_dst(wmrr[3:0]) ? a_q : p_src;
    always_comb begin
        a_addr = pa; a_we = 1'b0; a_wd = 1'b0;
        unique case (as_s)
            A_WR: begin
                a_we = wen[0] && fben[0];
                a_wd = rule(prr[3:0], second ? din[0] : din[8], a_q);
            end
            M_SRC: a_addr = m_saddr;
            M_DST: a_addr = m_daddr;
            M_PUT: begin
                a_addr = m_daddr; a_we = 1'b1;
                a_wd = rule(wmrr[3:0], m_src_now, no_dst(wmrr[3:0]) ? 1'b0 : a_q);
            end
            default: ;
        endcase
    end
    always_ff @(posedge clk) begin
        if (a_we) fb[a_addr] <= a_wd;
        a_q <= fb[a_addr];
    end

    // ---- the acknowledge and the read data ----------------------------------
    wire in_none = a[23:16] == 8'h56 && !in_lo && !in_rom && !in_tc;
    wire reg_ack = go_reg && (in_lo || in_rom || in_tc || in_none);
    assign done  = reg_ack || (as_s == A_DONE);
    assign dtack = done;

    logic [15:0] rq;
    always_comb begin
        rq = 16'hFFFF;
        if (in_none) rq = 16'h0000;
        // the last byte's pixel is still in a_q (rd_pend) during A_DONE
        if (in_fb) rq = {(rd_pend && !rd_second) ? {7'd0, a_q && ren[0]} : rbuf_hi,
                         (rd_pend &&  rd_second) ? {7'd0, a_q && ren[0]} : rbuf_lo};
        else if (in_lo) rq = a[1] ? {8'hFF, ie, vt_pend || mv_pend, lvl, 3'b000}
                                  : {8'hFF, rom[0]};
        else if (in_rom) rq = {8'hFF, rom_q};
        else if (in_tc) begin
            unique case (ro)
                12'h020: rq = {7'd0, in_vb, 8'h00};
                12'h022, 12'h04E: rq = {busy, 8'h00};
                12'h024: rq = {vtr_req, 8'h00};
                12'h026: rq = {mv_req, 8'h00};
                12'h040: rq = {nblank, 8'h00};
                12'h044: rq = {wen, 8'h00};
                12'h046: rq = {ren, 8'h00};
                12'h048: rq = {fben, 8'h00};
                12'h075: rq = {prr, 8'h00};
                12'h077: rq = {8'h00, wmrr};
                12'h079: rq = sx;  12'h07B: rq = sy;
                12'h07D: rq = dx;  12'h07F: rq = dy;
                12'h081: rq = ww;  12'h083: rq = wh;
                default: rq = other[ro[8:1]];
            endcase
        end
    end
    assign dout    = rq;
    assign dout_oe = cs && rw && dtack;

    // ---- the interrupt --------------------------------------------------------
    wire ir = vt_pend || mv_pend;
    always_comb begin
        irq = '0;
        if (ie && ir && lvl != 3'd0) irq[lvl] = 1'b1;
    end
    wire _unused = &{1'b0, a[23:20] == 4'h3};
endmodule

`default_nettype wire
