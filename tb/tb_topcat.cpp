// tb_topcat.cpp - the 98544-style display card (topcat.sv).
//
//     make check-topcat      (built small: a 64 x 16 frame buffer shown as
//                             64 x 8 in an 80 x 12 raster)
//
// Expectations: the Monochrome Display Card Theory of Operation
// (A-5958-4356-9): the decode (2.1: registers 1 and 3 at 0x560000-3, the
// ID ROM to 0x563FFF, the Topcat at 0x564000-0x565FFF, the frame buffer at
// 0x200000), every access in the space acknowledged (2.2), a write to
// register 1 a soft reset clearing the interrupt register (3.1), the
// interrupt register's level bits and enable (ch. 4), unused planes
// reading zero (2.1.5). The Topcat's registers and replacement rules are
// NetBSD's (hp300/dev/topcatreg.h, stand/common/ite_tc.c: RR_COPY 3,
// RR_CLEAR 0, RR_XOR 6, RR_COPYINVERTED 12) and so UNVERIFIED, as
// doc/topcat.md says. None was obtained by running the core.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vtopcat.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static Vtopcat *t;
static int fails, checks;
static const int FBW = 64, HACT = 64, HTOT = 80, VACT = 8, VTOT = 12;
static const int HS_AT = 68, HS_W = 4, VS_AT = 9, VS_W = 1;

static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
static void idle() { t->cs = 0; t->eval(); clk(); }
static uint8_t rom(int i) { return (uint8_t)(((i * 7 + 3) ^ (i >> 5)) & 0xff); }    // tb/topcat_test.hex

// a DIO cycle: returns clocks to dtack (0 = none within the limit)
static int cyc(uint32_t addr, bool rd, bool u, bool l, uint16_t d, uint16_t *q = nullptr, int limit = 64) {
    t->cs = 1; t->a = (addr & 0xFFFFFF) >> 1; t->rw = rd; t->uds = u; t->lds = l; t->din = d;
    for (int n = 1; n <= limit; n++) {
        t->eval();
        if (t->dtack) {
            if (q) *q = t->dout;
            clk(); idle();
            return n;
        }
        clk();
    }
    idle();
    return 0;
}
static uint16_t rd16(uint32_t a) { uint16_t q = 0; cyc(a, true, true, true, 0, &q); return q; }
static uint8_t rd8(uint32_t a) { uint16_t q = 0; cyc(a, true, !(a & 1), a & 1, 0, &q); return (a & 1) ? (q & 0xff) : (q >> 8); }
static void wr16(uint32_t a, uint16_t v) { cyc(a, false, true, true, v); }
static void wr8(uint32_t a, uint8_t v) { cyc(a, false, !(a & 1), a & 1, (uint16_t)(v << 8 | v)); }
static void wreg(uint32_t off, uint8_t v) { wr16(0x560000 + off, (uint16_t)(v << 8)); }   // a byte register, D15..8
static uint32_t fbaddr(int x, int y) { return 0x200000 + y * FBW + x; }
static int pix(int x, int y) { t->dbg_addr = y * FBW + x; t->eval(); return t->dbg_pixel; }
static void pixels(int n) { for (int i = 0; i < n; i++) { t->pix_en = 1; clk(); } t->pix_en = 0; t->eval(); }
static void wait_idle() { for (int i = 0; i < 100000 && (rd16(0x564044) >> 8); i++) ; }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vtopcat;
    t->rst = 1; t->pix_en = 0; idle(); clk(); t->rst = 0; idle();

    printf("the card's decode\n");
    uint16_t q;
    ck("register 1 reads the ID ROM's first byte", rd8(0x560001), rom(0));
    ck("... and acknowledges", cyc(0x560001, true, false, true, 0) > 0, 1);
    ck("an even byte in the space acknowledges too", cyc(0x560000, true, true, false, 0) > 0, 1);
    ck("ID ROM byte 2 at 0x560005", rd8(0x560005), rom(2));
    ck("ID ROM byte 0x1FFF at 0x563FFF", rd8(0x563FFF), rom(0x1FFF));
    ck("ID ROM byte 0x10 at 0x560021", rd8(0x560021), rom(0x10));
    ck("Topcat space acknowledges (0x564000)", cyc(0x564000, true, true, true, 0) > 0, 1);
    ck("Topcat space acknowledges (0x565FFE)", cyc(0x565FFE, true, true, true, 0) > 0, 1);
    ck("0x566000 is acknowledged too (2.2: the whole space)", cyc(0x566000, true, true, true, 0, &q, 20) > 0, 1);
    ck("... and reads 0 (nothing drives it)", q, 0x0000);
    ck("0x56FFFE is acknowledged", cyc(0x56FFFE, true, true, true, 0, nullptr, 20) > 0, 1);
    ck("0x566002 (a colour card's colour map busy) reads 0", rd16(0x566002), 0x0000);
    wr16(0x566010, 0x1234);
    ck("0x566010 keeps nothing written there", rd16(0x566010), 0x0000);
    wr16(0x564010, 0x1234);
    ck("... where a Topcat register (0x564010) does", rd16(0x564010), 0x1234);
    ck("the frame buffer acknowledges", cyc(0x200000, true, true, true, 0) > 0, 1);
    ck("... to its last byte (0x2FFFFF)", cyc(0x2FFFFF, true, false, true, 0) > 0, 1);

    printf("the interrupt register\n");
    ck("register 3 after reset: IE 0, no request, level 0", rd8(0x560003), 0x00);
    wr8(0x560003, 0x80 | (6 << 3));
    ck("IE and level 6 read back", rd8(0x560003), 0x80 | (6 << 3));
    wr8(0x560001, 0x00);
    ck("a write to register 1 clears them (soft reset)", rd8(0x560003), 0x00);
    ck("... and register 1 still reads the ID", rd8(0x560001), rom(0));

    printf("frame buffer\n");
    wreg(0x4088, 1); wreg(0x408C, 1); wreg(0x4090, 1); wreg(0x40EA, 3);
    ck("wen reads back", rd16(0x564088) >> 8, 1);
    ck("prr reads back", rd16(0x5640EA) >> 8, 3);
    wr8(fbaddr(5, 3), 0xFF);
    ck("a byte written 0xFF lights its pixel", pix(5, 3), 1);
    ck("... and reads back 0x01: the planes the card lacks read 0", rd8(fbaddr(5, 3)), 0x01);
    ck("the neighbour is untouched", pix(6, 3), 0);
    wr8(fbaddr(6, 3), 0xFE);
    ck("0xFE: plane 0 is D0", pix(6, 3), 0);
    wr16(fbaddr(10, 4), 0x0100);
    ck("a word: the even byte is the left pixel", pix(10, 4), 1);
    ck("... and the odd byte the right one", pix(11, 4), 0);
    wr16(fbaddr(12, 4), 0x0001);
    ck("word 0x0001: left 0", pix(12, 4), 0);
    ck("word 0x0001: right 1", pix(13, 4), 1);
    ck("a word read of (12,4)-(13,4)", rd16(fbaddr(12, 4)), 0x0001);
    wreg(0x408C, 0);
    ck("ren 0: the plane reads 0", rd8(fbaddr(5, 3)), 0x00);
    wreg(0x408C, 1);
    wreg(0x4088, 0);
    wr8(fbaddr(20, 2), 0xFF);
    ck("wen 0: nothing written", pix(20, 2), 0);
    wreg(0x4088, 1); wreg(0x4090, 0);
    wr8(fbaddr(20, 2), 0xFF);
    ck("fben 0: nothing written", pix(20, 2), 0);
    wreg(0x4090, 1);

    printf("replacement rules (CPU writes)\n");
    wr8(fbaddr(30, 1), 0x01);           // copy: lit
    wreg(0x40EA, 6);                    // xor
    wr8(fbaddr(30, 1), 0x01);
    ck("RR_XOR: 1 ^ 1 = 0", pix(30, 1), 0);
    wr8(fbaddr(30, 1), 0x01);
    ck("RR_XOR: 0 ^ 1 = 1", pix(30, 1), 1);
    wr8(fbaddr(30, 1), 0x00);
    ck("RR_XOR: 1 ^ 0 = 1", pix(30, 1), 1);
    rd8(fbaddr(40, 1));                 // another pixel (0) read in between
    wr8(fbaddr(30, 1), 0x01);
    ck("RR_XOR reads its own destination, not the last pixel read", pix(30, 1), 0);
    wr8(fbaddr(30, 1), 0x01);
    wreg(0x40EA, 0);
    wr8(fbaddr(30, 1), 0x01);
    ck("RR_CLEAR", pix(30, 1), 0);
    wreg(0x40EA, 15);
    wr8(fbaddr(30, 1), 0x00);
    ck("RR_SET", pix(30, 1), 1);
    wreg(0x40EA, 12);
    wr8(fbaddr(30, 1), 0x01);
    ck("RR_COPYINVERTED of 1", pix(30, 1), 0);
    wr8(fbaddr(30, 1), 0x00);
    ck("RR_COPYINVERTED of 0", pix(30, 1), 1);
    wreg(0x40EA, 1);                    // and
    wr8(fbaddr(30, 1), 0x00);
    ck("GX and: 1 & 0", pix(30, 1), 0);
    wreg(0x40EA, 7);                    // or
    wr8(fbaddr(30, 1), 0x00);
    ck("GX or: 0 | 0", pix(30, 1), 0);
    wr8(fbaddr(30, 1), 0x01);
    ck("GX or: 0 | 1", pix(30, 1), 1);
    wreg(0x40EA, 3);

    printf("the raster\n");
    // clear and draw a known picture: a diagonal and row 7 lit
    for (int y = 0; y < 16; y++) for (int x = 0; x < FBW; x += 2) wr16(fbaddr(x, y), 0);
    for (int y = 0; y < VACT; y++) wr8(fbaddr(y * 3, y), 1);
    for (int x = 0; x < HACT; x++) wr8(fbaddr(x, 7), 1);
    wr8(fbaddr(0, 9), 1);               // a pixel below the display
    wreg(0x4080, 0);
    t->rst = 0;
    // walk to the top of a frame
    int guard = 0;
    while (!(t->vsync) && guard++ < 20000) pixels(1);
    while (t->vsync && guard++ < 20000) pixels(1);
    // now at line VS_AT+VS_W; go to line 0, pixel 0 (the outputs lag a clock)
    pixels((VTOT - (VS_AT + VS_W)) * HTOT - 1);
    pixels(1);
    int de0 = t->de;
    ck("de at the first pixel of a frame", de0, 1);
    ck("nblank 0: nothing shown", t->pixel, 0);
    wreg(0x4080, 1);
    // a frame: collect what is shown
    int lit = 0, wrong = 0, deN = 0, hs = 0, vs = 0, hs_first = -1, vs_first = -1;
    for (int y = 0; y < VTOT; y++)
        for (int x = 0; x < HTOT; x++) {
            if (!(x == 0 && y == 0)) pixels(1);
            int want = (x < HACT && y < VACT) && ((x == y * 3) || y == 7);
            if (t->pixel != want) { if (!wrong) printf("  first wrong pixel at (%d,%d): %d\n", x, y, t->pixel); wrong++; }
            lit += t->pixel;
            deN += t->de;
            if (y == 0 && t->hsync) { hs++; if (hs_first < 0) hs_first = x; }
            if (x == 0 && t->vsync) { vs++; if (vs_first < 0) vs_first = y; }
        }
    ck("the frame shows the picture, pixel for pixel", wrong, 0);
    ck("lit pixels: the diagonal and row 7", lit, (VACT - 1) + HACT);
    ck("de for HACT x VACT pixels", deN, HACT * VACT);
    ck("hsync HSYNC_W pixels a line", hs, HS_W);
    ck("hsync starts at HSYNC_AT", hs_first, HS_AT);
    ck("vsync VSYNC_W lines", vs, VS_W);
    ck("vsync starts at line VSYNC_AT", vs_first, VS_AT);
    // vblank register
    pixels(1);                          // back to (0,0) +
    ck("vblank 0 in the picture", rd16(0x564040) >> 8 & 1, 0);
    pixels(VACT * HTOT);
    ck("vblank 1 below it", rd16(0x564040) >> 8 & 1, 1);
    wreg(0x4080, 0);

    printf("window mover\n");
    // a 4 x 2 block at (8,10) copied to (40,12)
    for (int y = 0; y < 16; y++) for (int x = 0; x < FBW; x += 2) wr16(fbaddr(x, y), 0);
    wr8(fbaddr(8, 10), 1); wr8(fbaddr(10, 10), 1); wr8(fbaddr(9, 11), 1); wr8(fbaddr(11, 11), 1);
    wr16(0x5640F2, 8); wr16(0x5640F6, 10); wr16(0x5640FA, 40); wr16(0x5640FE, 12);
    wr16(0x564102, 4); wr16(0x564106, 2);
    ck("source_x reads back", rd16(0x5640F2), 8);
    ck("wheight reads back", rd16(0x564106), 2);
    cyc(0x5640EE, false, false, true, 3);        // wmrr: copy (D7..0)
    ck("wmrr reads back on D7..0", rd16(0x5640EE) & 0xff, 3);
    wreg(0x409C, 1);
    ck("busy while it moves", rd16(0x564044) >> 8, 1);
    // HP-UX 9 polls the move register (0x409C) for the mover; reading it
    // shows the busy planes as 0x4044 does (UNVERIFIED: HP-UX only; with
    // zeros there a frame buffer access is made while the mover holds
    // the bus and the 5.6 us timer ends it)
    ck("0x409C reads the busy planes while it moves", rd16(0x56409C) >> 8, 1);
    wait_idle();
    ck("busy clears", rd16(0x564044) >> 8, 0);
    ck("0x409C reads 0 when it is done", rd16(0x56409C) >> 8, 0);
    int ok = 1;
    for (int y = 0; y < 2; y++) for (int x = 0; x < 4; x++)
        if (pix(40 + x, 12 + y) != pix(8 + x, 10 + y)) ok = 0;
    ck("the block arrived", ok, 1);
    ck("(40,12) lit", pix(40, 12), 1);
    ck("(41,12) dark", pix(41, 12), 0);
    ck("(43,13) lit", pix(43, 13), 1);
    ck("nothing past its width", pix(44, 12), 0);
    ck("nothing past its height", pix(40, 14), 0);
    ck("the source is kept", pix(8, 10), 1);
    // overlapping, destination to the right: copied from the far end
    for (int x = 0; x < FBW; x += 2) wr16(fbaddr(x, 0), 0);
    for (int x = 0; x < 6; x++) wr8(fbaddr(x, 0), (x % 3) == 0);   // 1 0 0 1 0 0
    wr16(0x5640F2, 0); wr16(0x5640F6, 0); wr16(0x5640FA, 2); wr16(0x5640FE, 0);
    wr16(0x564102, 6); wr16(0x564106, 1);
    wreg(0x409C, 1); wait_idle();
    int want_ov[8] = { 1, 0, 1, 0, 0, 1, 0, 0 };
    ok = 1;
    for (int x = 0; x < 8; x++) if (pix(x, 0) != want_ov[x]) ok = 0;
    ck("overlap to the right copies the source unchanged", ok, 1);
    // overlapping, destination to the left
    for (int x = 0; x < FBW; x += 2) wr16(fbaddr(x, 0), 0);
    for (int x = 2; x < 8; x++) wr8(fbaddr(x, 0), (x % 3) == 2);  // x=2,5 lit
    wr16(0x5640F2, 2); wr16(0x5640FA, 0);
    wreg(0x409C, 1); wait_idle();
    int want_ol[8] = { 1, 0, 0, 1, 0, 0, 0, 0 };
    ok = 1;
    for (int x = 0; x < 6; x++) if (pix(x, 0) != want_ol[x]) ok = 0;
    ck("overlap to the left too", ok, 1);
    // a fill with RR_SET, then XOR it away
    wr16(0x5640F2, 20); wr16(0x5640F6, 2); wr16(0x5640FA, 20); wr16(0x5640FE, 2);
    wr16(0x564102, 3); wr16(0x564106, 3);
    cyc(0x5640EE, false, false, true, 15);
    wreg(0x409C, 1); wait_idle();
    ck("RR_SET fills (20,2)", pix(20, 2), 1);
    ck("RR_SET fills (22,4)", pix(22, 4), 1);
    ck("RR_SET leaves (23,2)", pix(23, 2), 0);
    cyc(0x5640EE, false, false, true, 6);
    wr16(0x5640F2, 40);                 // source (40,2): dark
    wreg(0x409C, 1); wait_idle();
    ck("RR_XOR with a dark source keeps (21,3)", pix(21, 3), 1);
    wr16(0x5640F2, 20);                 // source = destination: x ^ x
    wreg(0x409C, 1); wait_idle();
    ck("RR_XOR of a block with itself clears it", pix(21, 3), 0);
    wreg(0x409C, 0);
    ck("a move on no plane does nothing", rd16(0x564044) >> 8, 0);

    printf("the rule registers are per plane: wen picks (Linux hpfb_fillrect)\n");
    // hpfb's fill: wen = colour, wmrr SET; wen = !colour, wmrr CLEAR;
    // then a move of the rectangle onto itself. One plane, colour 1.
    wreg(0x4088, 1);
    for (int x = 0; x < 8; x += 2) wr16(fbaddr(200 + x, 30), 0);
    cyc(0x5640EE, false, false, true, 0xF);
    wreg(0x4088, 0);
    cyc(0x5640EE, false, false, true, 0x0);
    ck("a wmrr written with wen 0 is not stored", rd16(0x5640EE) & 0xff, 0xF);
    wr16(0x5640F2, 200); wr16(0x5640F6, 30); wr16(0x5640FA, 200); wr16(0x5640FE, 30);
    wr16(0x564102, 8); wr16(0x564106, 1);
    wreg(0x409C, 1); wait_idle();
    ok = 1;
    for (int x = 0; x < 8; x++) ok &= pix(200 + x, 30) == 1;
    ck("... so the fill sets its pixels", ok, 1);
    wreg(0x4088, 0);
    wreg(0x40EA, 0);
    wreg(0x4088, 1);
    ck("a prr written with wen 0 is not stored", rd16(0x5640EA) >> 8, 3);
    wr8(fbaddr(210, 30), 0xFF);
    ck("... and a write still copies", pix(210, 30), 1);
    cyc(0x5640EE, false, false, true, 3);

    printf("interrupts\n");
    wr8(0x560003, 0x80 | (3 << 3));
    wreg(0x404C, 1);                    // move_request
    cyc(0x5640EE, false, false, true, 3);
    wreg(0x409C, 1);
    ck("no interrupt while the move runs", t->irq, 0);
    wait_idle();
    ck("the move's end requests level 3", t->irq, 1 << (3 - 1));
    ck("register 3 shows the request (D6)", rd8(0x560003), 0x80 | 0x40 | (3 << 3));
    wreg(0x404C, 1);
    ck("writing move_request clears it", t->irq, 0);
    wr8(0x560003, 0x00 | (3 << 3));
    wreg(0x409C, 1); wait_idle();
    ck("IE 0: no interrupt", t->irq, 0);
    ck("... but the request shows", rd8(0x560003) & 0x40, 0x40);
    wreg(0x404C, 0);
    wr8(0x560003, 0x80 | (4 << 3));
    wreg(0x4048, 1);                    // vtrace_request
    guard = 0;
    while (!t->irq && guard++ < VTOT * HTOT + 10) pixels(1);
    ck("vertical blank requests level 4", t->irq, 1 << (4 - 1));
    ck("vblank reads 1 when it does", rd16(0x564040) >> 8 & 1, 1);
    wreg(0x4048, 1);
    ck("writing vtrace_request clears it", t->irq, 0);

    printf("reset\n");
    wreg(0x4080, 1);
    t->rst = 1; clk(); t->rst = 0; idle();
    ck("a hard reset clears the interrupt register", rd8(0x560003), 0x00);
    ck("... and nblank", rd16(0x564080) >> 8, 0);
    ck("... but not the frame buffer", pix(40, 12), 1);

    printf("tb_topcat: %d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
