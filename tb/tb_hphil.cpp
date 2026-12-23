// tb_hphil.cpp - the keyboard controller's host protocol (hphil.sv).
//
//     make check-hphil      (SELFTEST_CLKS=50, BUSY_CLKS=4)
//
// Expectations: the Model 310 Processor Board document (data register at
// +1, command at +3, repeated every 4 bytes, p.22), NetBSD's standalone
// HIL code (stand/common/hilreg.h: HIL_DATA_RDY 0x01, HIL_BUSY 0x02, the
// kind in status bits 7..4, HIL_INTON 0x5C, HIL_INTOFF 0x5D, HIL_CNMT
// 0xB2, HIL_READKBDLANG 0x12, HIL_READKBDSADR 0xF9, HIL_WRITELPCTRL 0xEB /
// READLPCTRL 0xFB, HIL_SETTONE 0xA3; hil.c: a cooked key is kind 8..B
// with its code in the data register), Linux hp300/config.c (RTC: 0xE0
// SETREG, 0xC2 WRITEREG, 0xC3 READREG, an answer of kind 4) and the 340
// boot ROM (the self-test report 0x8E of kind 7 after reset, ROM 0x1540;
// the kind kept after the data is read, ROM 0x1548). doc/hphil.md marks
// all of it UNVERIFIED. None was obtained by running the core.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vhphil.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static Vhphil *t;
static int fails, checks;

static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
static void idle() { t->cs = 0; t->h_push = 0; t->h_nmi = 0; t->h_rtc_wr = 0; t->eval(); clk(); }
static uint8_t acc(int a1, bool rd, uint8_t d = 0) {
    t->cs = 1; t->a1 = a1; t->rw = rd; t->din = d; t->eval();
    uint8_t q = t->dout;
    int ack = t->dtack;
    clk(); idle();
    if (!ack) { printf("  (no dtack)\n"); fails++; }
    return q;
}
static uint8_t st() { return acc(1, true); }
static uint8_t data() { return acc(0, true); }
static void cmd(uint8_t c) { for (int g = 0; g < 1000 && (st() & 2); g++) ; acc(1, false, c); }
static void wdata(uint8_t d) { for (int g = 0; g < 1000 && (st() & 2); g++) ; acc(0, false, d); }
static int wait_ready(int lim = 200) { for (int i = 0; i < lim; i++) if (st() & 1) return 1; return 0; }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vhphil;
    t->rst = 1; idle(); clk(); t->rst = 0; idle();

    printf("the self-test after reset\n");
    ck("nothing waiting at first", st() & 1, 0);
    for (int i = 0; i < 60; i++) clk();
    uint8_t s = st();
    ck("then a byte waits", s & 1, 1);
    ck("of kind 7 (the self-test)", s >> 4, 7);
    ck("its value 0x8E", data(), 0x8E);
    s = st();
    ck("after the read nothing waits", s & 1, 0);
    ck("... but the status keeps kind 7 (ROM 0x1548)", s >> 4, 7);
    ck("reading the status again: the same", st(), s);
    ck("no interrupt: interrupts off after reset", t->irq1, 0);

    printf("busy\n");
    acc(1, false, 0x5D);
    ck("busy after a command", st() & 2, 2);
    for (int i = 0; i < 6; i++) clk();
    ck("busy clears", st() & 2, 0);

    printf("answers\n");
    cmd(0x12);
    ck("READKBDLANG answers", wait_ready(), 1);
    s = st();
    ck("... with kind 4", s >> 4, 4);
    ck("... US ASCII (0x1F)", data(), 0x1F);
    cmd(0xF9);
    wait_ready();
    ck("READKBDSADR: a keyboard at address 1", data(), 0x01);
    cmd(0x11);
    ck("0x11 answers", wait_ready(), 1);
    ck("0x11: the configuration byte", data(), 0x00);
    cmd(0xEB); wdata(0x97);
    cmd(0xFB);
    wait_ready();
    ck("WRITELPCTRL then READLPCTRL", data(), 0x97);
    cmd(0x5F);
    for (int i = 0; i < 10; i++) clk();
    ck("an unknown command answers nothing", st() & 1, 0);
    cmd(0x31);
    for (int i = 0; i < 10; i++) clk();
    ck("0x31 answers nothing", st() & 1, 0);

    printf("two answers queue\n");
    cmd(0x12); cmd(0xF9);
    ck("first", data(), 0x1F);
    ck("second", data(), 0x01);
    ck("then empty", st() & 1, 0);

    printf("the beeper\n");
    cmd(0xA3); wdata(0xCD); wdata(0x04);
    ck("SETTONE's two bytes", t->tone, 0x04CD);

    printf("interrupts and keys\n");
    cmd(0x5C);
    ck("INTON with nothing waiting: no interrupt", t->irq1, 0);
    t->h_push = 1; t->h_kind = 0xB0; t->h_byte = 0x39; t->eval();
    ck("a key pushed is taken", t->h_ack, 1);
    clk(); idle();
    ck("a key waiting: interrupt level 1", t->irq1, 1);
    s = st();
    ck("kind B (key only)", s >> 4, 0xB);
    ck("the keycode (0x39, Return)", data(), 0x39);
    ck("read: the interrupt drops", t->irq1, 0);
    t->h_push = 1; t->h_kind = 0xA0; t->h_byte = 0x70; clk(); idle();
    ck("a shifted key: kind A", st() >> 4, 0xA);
    data();
    cmd(0x5D);
    t->h_push = 1; t->h_kind = 0xB0; t->h_byte = 0x41; clk(); idle();
    ck("INTOFF: a key waits without an interrupt", t->irq1, 0);
    ck("... and is there", data(), 0x41);
    // a push in the clock of a command's answer is not taken
    t->cs = 1; t->a1 = 1; t->rw = 0; t->din = 0x12;
    t->h_push = 1; t->h_kind = 0xB0; t->h_byte = 0x55; t->eval();
    ck("a push loses to a command's answer", t->h_ack, 0);
    clk(); idle();
    ck("... the answer is there", data(), 0x1F);
    ck("... and only it", st() & 1, 0);
    // a full queue
    for (int i = 0; i < 8; i++) { t->h_push = 1; t->h_kind = 0xB0; t->h_byte = (uint8_t)i; clk(); idle(); }
    ck("eight in the queue: no room", t->h_room, 0);
    t->h_push = 1; t->eval();
    ck("a ninth is refused", t->h_ack, 0);
    idle();
    int ord = 1;
    for (int i = 0; i < 8; i++) if (data() != i) ord = 0;
    ck("they come out in order", ord, 1);
    ck("room again", t->h_room, 8);

    printf("the NMI\n");
    t->h_nmi = 1; clk(); idle();
    ck("the RESET key raises the NMI", t->nmi, 1);
    cmd(0xB2);
    ck("CNMT clears it", t->nmi, 0);

    printf("the real-time clock\n");
    for (int r = 0; r < 13; r++) { t->h_rtc_wr = 1; t->h_rtc_idx = r; t->h_rtc_val = (r * 3) % 10; clk(); idle(); }
    cmd(0xE0); wdata(5); cmd(0xC3);
    wait_ready();
    ck("READREG answers with kind 4", st() >> 4, 4);
    ck("register 5's digit", data(), 5);
    cmd(0xE0); wdata(12); cmd(0xC3); wait_ready();
    ck("register 12's digit", data(), 6);
    cmd(0xE0); wdata((7 << 4) | 3); cmd(0xC2);
    cmd(0xC3); wait_ready();
    ck("WRITEREG then READREG", data(), 7);
    ck("the host sees the digit", (long)((t->rtc >> (4 * 3)) & 0xf), 7);

    printf("the address\n");
    t->cs = 1; t->a1 = 0; t->rw = 1; t->eval();
    ck("data register at +1 acknowledges", t->dtack, 1);
    idle();

    printf("reset\n");
    cmd(0x5C);
    t->rst = 1; clk(); t->rst = 0; idle();
    ck("reset: interrupts off", t->irq1, 0);
    ck("... the queue empty", st() & 1, 0);
    for (int i = 0; i < 60; i++) clk();
    ck("... the self-test report waits", st() & 1, 1);
    ck("... without an interrupt (INTON forgotten)", t->irq1, 0);
    ck("... and is the self-test again", data(), 0x8E);

    printf("tb_hphil: %d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
