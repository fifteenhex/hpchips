// hphil.sv - the HP 9000/300 keyboard controller (an 8042 running HP's
// firmware, 1820-4319 on the Model 310) as the CPU sees it: a status and
// command register, a data register, interrupt level 1, and the HP-HIL
// keyboard, beeper and real-time clock behind them.
//
// THE 8042's FIRMWARE IS NOT ON THE VM (HP drawing A-1820-4319-2 is not
// either), so this is a model of its host protocol, and every byte of it
// is UNVERIFIED (doc/hphil.md lists where each came from): the Model 310
// Processor Board document (two registers, data at 0x420001 and command at
// 0x420003, repeated every 4 bytes through 0x420000-0x42FFFF; the 8042
// does the keyboard, beeper, HP-HIL and the RTC, p.21-22), NetBSD's
// standalone keyboard code (hp300/stand/common/hilreg.h, hil.c: status
// bits, the command codes, cooked key reports), Linux (hp300/config.c:
// the RTC commands; input/keyboard/hilkbd.c) and the 340 boot ROM's own
// conversation with it.
//
//   read  +3  status: [7:4] the kind of the byte in the data register
//             (4 a command's answer, 5 HIL status, 6 HIL data, 7 the
//             self-test, 8..B a cooked key with CTRL/SHIFT), [1] busy,
//             [0] a byte is waiting
//   read  +1  data: the waiting byte (the status keeps its kind)
//   write +3  a command
//   write +1  a command's data byte
//
// After a reset the controller tests itself and reports 0x8E with kind 7
// (the boot ROM waits for exactly that, 0x1534). Commands with an answer:
// 0x11 (configuration), 0x12 (keyboard language), 0xF9 (keyboards on the
// loop), 0xFA, 0xFB (loop status and control), 0x05, 0xC3 (an RTC digit).
// 0x5C/0x5D turn the interrupt on and off, 0xB2 clears the NMI, 0xE0 sets
// the RTC register pointer from the next data byte (low nibble; a write
// carries its value in the high nibble), 0xC2 writes it. Every other
// command, and its data bytes, is taken and ignored.
//
// A key reaches the CPU as kind 8..B and its keycode, put in the queue by
// the host (`h_push`); the interrupt is level 1 while a byte waits and the
// interrupt is on. The RTC's thirteen BCD digits are set by the host and
// do not advance (a gap).
//
// SPDX-License-Identifier: GPL-2.0-or-later

`default_nettype none

module hphil #(
    parameter int unsigned SELFTEST_CLKS = 1000,  // reset to the self-test report
    parameter int unsigned BUSY_CLKS     = 16,    // busy after each write
    parameter logic [7:0]  CONFIG        = 8'h00, // command 0x11's answer
    parameter logic [7:0]  LANG          = 8'h1F  // US ASCII (NetBSD KBD_US)
) (
    input  var logic        clk,
    input  var logic        rst,

    // the CPU's side
    input  var logic        cs,             // held for the cycle
    input  var logic        a1,             // 0: data (+1), 1: status/command (+3)
    input  var logic        rw,
    input  var logic [7:0]  din,
    output var logic [7:0]  dout,
    output var logic        dtack,          // one clock
    output var logic        irq1,           // interrupt level 1
    output var logic        nmi,            // level 7: the keyboard's RESET key

    // the host's side: keys and other reports into the queue
    input  var logic        h_push,
    input  var logic [7:0]  h_kind,         // the status byte's kind, [7:4]
    input  var logic [7:0]  h_byte,
    output var logic [3:0]  h_room,
    output var logic        h_ack,          // h_push was taken
    input  var logic        h_nmi,          // the RESET key pressed
    input  var logic        h_rtc_wr,
    input  var logic [3:0]  h_rtc_idx,
    input  var logic [3:0]  h_rtc_val,
    output var logic [51:0] rtc,            // the thirteen digits, digit 0 low
    output var logic [7:0]  last_cmd,       // for a host to watch
    output var logic [15:0] tone            // the last beeper setting (0xA3)
);
    // ---- the queue: kind and byte --------------------------------------
    localparam int QN = 8;
    logic [7:0] q_kind [QN];
    logic [7:0] q_byte [QN];
    logic [3:0] q_n;
    logic [7:0] kind;                // the kind the status shows
    logic       push;
    logic [7:0] push_kind, push_byte;

    // ---- the cycle ------------------------------------------------------
    logic cs_q;
    always_ff @(posedge clk) cs_q <= rst ? 1'b0 : cs;
    wire go   = cs && !cs_q;
    wire wcmd = go && !rw &&  a1;
    wire wdat = go && !rw && !a1;
    wire rdat = go &&  rw && !a1;
    assign dtack = go;

    logic [$clog2(BUSY_CLKS + 1)-1:0] busy_n;
    logic [$clog2(SELFTEST_CLKS + 1)-1:0] st_n;
    logic st_pending;
    logic inton, nmi_q;
    logic [7:0] cmd, lpctrl;
    logic [3:0] rtc_ptr;
    logic [3:0] rtc_d [13];
    logic [2:0] tone_n;

    always_comb begin
        push = 1'b0; push_kind = 8'h40; push_byte = 8'h00;
        if (st_pending && st_n == '0) begin
            push = 1'b1; push_kind = 8'h70; push_byte = 8'h8E;
        end else if (wcmd) begin
            unique case (din)
                8'h11: begin push = 1'b1; push_byte = CONFIG; end
                8'h12: begin push = 1'b1; push_byte = LANG; end
                8'h05: begin push = 1'b1; push_byte = 8'h00; end
                8'hF9: begin push = 1'b1; push_byte = 8'h01; end     // a keyboard at address 1
                8'hFA: begin push = 1'b1; push_byte = 8'h09; end     // one device, configured
                8'hFB: begin push = 1'b1; push_byte = lpctrl; end
                8'hC3: begin push = 1'b1; push_byte = {4'h0, rtc_ptr < 4'd13 ? rtc_d[rtc_ptr] : 4'h0}; end
                default: ;
            endcase
        end else if (h_push) begin
            push = 1'b1; push_kind = h_kind; push_byte = h_byte;
        end
    end

    // where a push lands: after the last byte, one place earlier when the
    // head is read in the same clock (tail = QN only when full: no push)
    wire [3:0] tail = (rdat && q_n != '0) ? q_n - 1'b1 : q_n;
    wire _unused_tail = &{1'b0, tail[3]};
    always_ff @(posedge clk) begin
        if (rst) begin
            q_n <= '0; kind <= 8'h00;
            busy_n <= '0; st_n <= ($bits(st_n))'(SELFTEST_CLKS); st_pending <= 1'b1;
            inton <= 1'b0; nmi_q <= 1'b0; cmd <= 8'h00; lpctrl <= 8'h00;
            rtc_ptr <= 4'd0; tone_n <= '0; tone <= '0;
        end else begin
            if (busy_n != '0) busy_n <= busy_n - 1'b1;
            if (st_pending) begin
                if (st_n != '0) st_n <= st_n - 1'b1;
                else st_pending <= 1'b0;
            end
            if (wcmd || wdat) busy_n <= ($bits(busy_n))'(BUSY_CLKS);
            if (h_nmi) nmi_q <= 1'b1;
            if (wcmd) begin
                cmd <= din;
                tone_n <= '0;
                unique case (din)
                    8'h5C: inton <= 1'b1;
                    8'h5D: inton <= 1'b0;
                    8'hB2: nmi_q <= 1'b0;
                    default: ;
                endcase
            end
            if (wdat) begin
                unique case (cmd)
                    8'hE0: rtc_ptr <= din[3:0];
                    8'hEB: lpctrl <= din;
                    8'hA3: begin
                        if (tone_n == 3'd0) tone[7:0] <= din;
                        else if (tone_n == 3'd1) tone[15:8] <= din;
                        tone_n <= tone_n + 1'b1;
                    end
                    default: ;
                endcase
            end
            // the queue: a read pops the head; a push goes on the tail
            if (rdat && q_n != '0) begin
                kind <= q_kind[0];
                for (int i = 0; i < QN - 1; i++) begin
                    q_kind[i] <= q_kind[i + 1];
                    q_byte[i] <= q_byte[i + 1];
                end
            end
            if (push && q_n != 4'(QN)) begin
                q_kind[tail[2:0]] <= push_kind;
                q_byte[tail[2:0]] <= push_byte;
            end
            q_n <= q_n - 4'((rdat && q_n != '0) ? 1 : 0) + 4'((push && q_n != 4'(QN)) ? 1 : 0);
        end
    end

    // the RTC's digits: a write is SETREG with (value << 4 | register),
    // then WRITEREG (Linux hp300_rtc_write)
    logic [7:0] rtc_wval;
    always_ff @(posedge clk) begin
        if (rst) begin
            rtc_wval <= 8'h00;
            for (int i = 0; i < 13; i++) rtc_d[i] <= 4'h0;
        end else begin
            if (wdat && cmd == 8'hE0) rtc_wval <= din;
            if (wcmd && din == 8'hC2 && rtc_wval[3:0] < 4'd13) rtc_d[rtc_wval[3:0]] <= rtc_wval[7:4];
            if (h_rtc_wr && h_rtc_idx < 4'd13) rtc_d[h_rtc_idx] <= h_rtc_val;
        end
    end
    for (genvar i = 0; i < 13; i++) begin : g_rtc
        assign rtc[4 * i +: 4] = rtc_d[i];
    end

    assign dout     = a1 ? {(q_n != '0) ? q_kind[0][7:4] : kind[7:4], 2'b00, busy_n != '0, q_n != '0}
                         : ((q_n != '0) ? q_byte[0] : 8'h00);
    assign irq1     = inton && q_n != '0;
    assign nmi      = nmi_q;
    assign h_room   = 4'(QN) - q_n;
    // a host push loses to the controller's own answer in the same clock
    assign h_ack    = h_push && push && push_kind == h_kind && push_byte == h_byte &&
                      !(st_pending && st_n == '0) && !wcmd && q_n != 4'(QN);
    assign last_cmd = cmd;
    wire _unused = &{1'b0, kind[3:0]};
endmodule

`default_nettype wire
