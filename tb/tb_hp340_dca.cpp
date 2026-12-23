// tb_hp340_dca.cpp - the built-in RS-232's DIO registers (hp340_dca.sv).
//
// Expectations: the DIO Bus Specification (5955-7669, 4.3: register 1 the
// ID, a write to it a card reset clearing IE; register 3 IE D7, IR D6,
// level D5..4 with 10 = level 5), the Model 340 Service Manual (p.50:
// level 5, the REM switch in the ID), the ID 0x42 / 0xC2 (Linux dio.h
// DCA1, DCA1REM), the UART at +0x11 on odd addresses (Linux 8250_hp300.c
// UART_OFFSET 17, regshift 1). None was obtained by running the core.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vhp340_dca.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static Vhp340_dca *t;
static int fails, checks;
static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
static void idle() { t->cs = 0; t->eval(); clk(); }
struct res { int dout, ack, ucs, uaddr, urst; };
static res acc(uint32_t off, bool rd, uint8_t d = 0, bool lds = true) {
    t->cs = 1; t->a = off >> 1; t->rw = rd; t->lds = lds; t->din = d; t->eval();
    res r = { t->dout, t->dtack, t->u_cs, t->u_addr, t->u_rst };
    clk(); idle();
    return r;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vhp340_dca;
    t->rem = 0; t->u_intr = 0; t->u_dout = 0x5A;
    t->rst = 1; idle(); t->rst = 0; idle();

    ck("ID 0x42 (HP98644, local)", acc(0x01, true).dout, 0x42);
    t->rem = 1;
    ck("ID 0xC2 with the REM switch on", acc(0x01, true).dout, 0xC2);
    t->rem = 0;
    ck("register 3 after reset: IE 0, level 5", acc(0x03, true).dout, 0x20);
    acc(0x03, false, 0x80);
    ck("IE set", acc(0x03, true).dout, 0xA0);
    t->u_intr = 1;
    ck("IR follows the UART's interrupt", acc(0x03, true).dout, 0xE0);
    t->eval();
    ck("IE and the UART's interrupt: level 5", t->irq5, 1);
    acc(0x03, false, 0x00);
    ck("IE clear: no interrupt", t->irq5, 0);
    ck("... but IR still reads", acc(0x03, true).dout & 0x40, 0x40);
    acc(0x03, false, 0x80);
    res r = acc(0x01, false, 0x00);
    ck("a write to register 1 resets the UART", r.urst, 1);
    ck("... and clears IE", acc(0x03, true).dout & 0x80, 0);
    t->u_intr = 0;
    r = acc(0x11, true);
    ck("+0x11 is the UART", r.ucs, 1);
    ck("... register 0", r.uaddr, 0);
    ck("... its data", r.dout, 0x5A);
    // a cycle held for several clocks strobes the UART once
    {
        int n = 0;
        t->cs = 1; t->a = 0x11 >> 1; t->rw = 1; t->lds = 1;
        for (int i = 0; i < 4; i++) { t->eval(); n += t->u_cs; clk(); }
        idle();
        ck("a long cycle strobes the UART once", n, 1);
    }
    r = acc(0x1B, true);
    ck("+0x1B is UART register 5 (LSR)", r.uaddr, 5);
    r = acc(0x1F, false, 0x33);
    ck("+0x1F is UART register 7", r.uaddr, 7);
    ck("... a write strobes it", r.ucs, 1);
    r = acc(0x10, true, 0, false);
    ck("an even byte does not strobe the UART", r.ucs, 0);
    ck("... but is acknowledged", r.ack, 1);
    r = acc(0x1011, true);
    ck("the UART repeats through the 64 KiB (+0x1011)", r.ucs, 1);
    ck("register 1 repeats (+0x2001)", acc(0x2001, true).dout, 0x42);
    r = acc(0x05, true);
    ck("register 5 is not there: 0xFF", r.dout, 0xFF);
    ck("register writes do not reset the UART", acc(0x03, false, 0x80).urst, 0);
    t->rst = 1; idle(); t->rst = 0; idle();
    ck("bus reset clears IE", acc(0x03, true).dout & 0x80, 0);

    printf("tb_hp340_dca: %d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
