// tb_hp340_glue.cpp - the HP 9000/340 CPU board glue against its documents.
//
//     make check-hp340_glue      (built with BUS_TIMEOUT=10)
//
// Expectations: the internal I/O map of the DIO Bus Specification
// (5955-7669, ch. 4: internal I/O 0x400000-0x5FFFFF, external select codes
// 0-31 at 0x600000 + 64 KiB each), the DIO-II guide (98562-90010: select
// codes 132-255 at 0x01000000 + 4 MiB each), the Model 340 Service Manual
// (98571-90030 p.50: RS-232 at select code 9; p.60: RAM at the top of the
// address space; p.83 ff.: eight self-test LEDs), the Model 310 Processor
// Board document (8042 at 0x420000-0x42FFFF, p.22; parity control at
// 0x5Bxxxx, p.14; the 5.6 us bus watchdog, p.9) and the 340 boot ROM's own
// accesses (doc/hp340.md). None was obtained by running the core.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vhp340_glue.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static Vhp340_glue *t;
static int fails, checks;
static const int TMO = 10;

static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
static void idle() { t->as = 0; t->dtack = 0; t->eval(); clk(); }
// start a cycle and look at the decode on its first clock
static void start(uint32_t a, bool rd, bool u = true, bool l = true, uint16_t d = 0) {
    t->as = 1; t->a = a >> 1; t->rw = rd; t->uds = u; t->lds = l; t->din = d; t->eval();
}
struct sel { int rom, tc, hil, hpib, ptm, dca; };
static sel look() { return { t->rom, t->tc, t->hil, t->hpib, t->ptm, t->dca }; }
static void cksel(const char *w, uint32_t a, bool rd, sel want) {
    idle(); start(a, rd);
    sel g = look();
    char b[160];
    snprintf(b, sizeof b, "%s (%08x %s): rom tc hil hpib ptm dca = %d%d%d%d%d%d", w, a, rd ? "read" : "write",
             want.rom, want.tc, want.hil, want.hpib, want.ptm, want.dca);
    ck(b, (g.rom << 5) | (g.tc << 4) | (g.hil << 3) | (g.hpib << 2) | (g.ptm << 1) | g.dca,
       (want.rom << 5) | (want.tc << 4) | (want.hil << 3) | (want.hpib << 2) | (want.ptm << 1) | want.dca);
    idle();
}
// a whole cycle nothing below acknowledges: clocks until the glue ends it
static int run(uint32_t a, bool rd, bool u, bool l, uint16_t d, int *berr, uint16_t *q = nullptr) {
    idle(); start(a, rd, u, l, d);
    for (int n = 1; n < 100; n++) {
        if (t->ack || t->berr) {
            *berr = t->berr;
            if (q) *q = t->dout;
            clk(); idle();
            return n;
        }
        clk();
    }
    *berr = -1;
    idle();
    return -1;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vhp340_glue;
    t->rst = 1; t->irq = 0; t->parity_err = 0; idle(); clk(); t->rst = 0; idle();

    printf("decode\n");
    cksel("ROM read at 0",                0x00000000, true,  {1,0,0,0,0,0});
    cksel("ROM read at the top",          0x0001FFFE, true,  {1,0,0,0,0,0});
    cksel("ROM write is not a ROM read",  0x0001FFFE, false, {0,0,0,0,0,0});
    cksel("past the ROM",                 0x00020000, true,  {0,0,0,0,0,0});
    cksel("frame buffer start",           0x00200000, true,  {0,1,0,0,0,0});
    cksel("frame buffer end",             0x002FFFFE, false, {0,1,0,0,0,0});
    cksel("past the frame buffer",        0x00300000, true,  {0,0,0,0,0,0});
    cksel("8042 data",                    0x00420000, true,  {0,0,1,0,0,0});
    cksel("8042 at 0x428003",             0x00428002, true,  {0,0,1,0,0,0});
    cksel("8042 block end",               0x0042FFFE, true,  {0,0,1,0,0,0});
    cksel("below the 8042",               0x0041FFFE, true,  {0,0,0,0,0,0});
    cksel("HP-IB at 0x478000",            0x00478000, true,  {0,0,0,1,0,0});
    cksel("HP-IB block start",            0x00470000, false, {0,0,0,1,0,0});
    cksel("display ID",                   0x00560000, true,  {0,1,0,0,0,0});
    cksel("Topcat registers",             0x00564088, false, {0,1,0,0,0,0});
    cksel("display block end",            0x0056FFFE, true,  {0,1,0,0,0,0});
    cksel("0x570000 is nothing",          0x00570000, true,  {0,0,0,0,0,0});
    cksel("6840 at 0x5F8000",             0x005F8000, true,  {0,0,0,0,1,0});
    cksel("6840 register 7",              0x005F800E, false, {0,0,0,0,1,0});
    cksel("0x5F0000 is nothing (24-bit probe)", 0x005F0000, true, {0,0,0,0,0,0});
    cksel("RS-232 select code 9",         0x00690000, true,  {0,0,0,0,0,1});
    cksel("RS-232 8250 LSR",              0x0069001A, true,  {0,0,0,0,0,1});
    cksel("select code 8 is empty",       0x00680000, true,  {0,0,0,0,0,0});
    cksel("select code 10 is empty",      0x006A0000, true,  {0,0,0,0,0,0});
    cksel("0x00690000 seen through 0x01690000 is not sc 9", 0x01690000, true, {0,0,0,0,0,0});
    cksel("RAM at the top is not the glue's", 0xFFFFFFFC, true, {0,0,0,0,0,0});
    cksel("0x01000000 is not the ROM (select code 132)", 0x01000000, true, {0,0,0,0,0,0});
    cksel("0xFF000000 is not the ROM", 0xFF000000, true, {0,0,0,0,0,0});
    t->as = 0; t->a = 0x00420000 >> 1; t->rw = 1; t->eval();
    ck("no cycle (as low): nothing selected", t->hil | t->tc | t->ptm | t->dca | t->hpib | t->rom, 0);
    {
        struct { const char *w; uint32_t a; bool rd; int want; } d[] = {
            {"98620 DMA at 0x500000",           0x00500000, true,  1},
            {"98620 DMA registers, channel 1",  0x00500200, false, 1},
            {"98620 DMA block end",             0x0050FFFE, true,  1},
            {"0x4F0000 is not the DMA",         0x004FFFFE, true,  0},
            {"0x510000 is not the DMA",         0x00510000, true,  0},
            {"0x01500000 is not the DMA",       0x01500000, true,  0},
            {"0xFF500000 is RAM, not the DMA",  0xFF500000, true,  0},
        };
        for (auto &e : d) {
            idle(); start(e.a, e.rd);
            char b[120];
            snprintf(b, sizeof b, "%s (%08x): dma = %d, nothing else", e.w, e.a, e.want);
            ck(b, (t->dma << 1) | (t->rom | t->tc | t->hil | t->hpib | t->ptm | t->dca), e.want << 1);
            idle();
        }
        t->as = 0; t->a = 0x00500000 >> 1; t->rw = 1; t->eval();
        ck("no cycle (as low): the DMA is not selected", t->dma, 0);
    }

    printf("select codes\n");
    idle(); start(0x00600000, true); ck("0x600000 is select code 0", t->sc, 0); ck("... a DIO address", t->dio, 1);
    idle(); start(0x007F0000, true); ck("0x7F0000 is select code 31", t->sc, 31);
    idle(); start(0x00690000, true); ck("0x690000 is select code 9", t->sc, 9);
    idle(); start(0x01000000, true); ck("0x01000000 is select code 132", t->sc, 132); ck("... a DIO address", t->dio, 1);
    idle(); start(0x01400000, true); ck("0x01400000 is select code 133", t->sc, 133);
    idle(); start(0x1FC00000, true); ck("0x1FC00000 is select code 255", t->sc, 255);
    idle(); start(0x20000000, true); ck("0x20000000 is no select code", t->dio, 0);
    idle(); start(0x00560000, true); ck("internal I/O is no select code", t->dio, 0);
    idle();

    printf("the bus error timer\n");
    int be, n;
    n = run(0x00500000, true, true, true, 0, &be);
    ck("nothing at 0x500000 (no DMA): a bus error", be, 1);
    ck("... after BUS_TIMEOUT clocks", n, TMO + 1);
    n = run(0x1FC00000, true, true, true, 0, &be);
    ck("empty DIO-II select code 255: a bus error", be, 1);
    // a device that acknowledges in time stops the timer
    idle(); start(0x005F8000, true);
    for (int i = 0; i < TMO - 2; i++) clk();
    t->dtack = 1; t->eval();
    ck("an acknowledge before the timeout: no bus error", t->berr, 0);
    for (int i = 0; i < TMO + 4; i++) { clk(); t->eval(); if (t->berr) break; }
    ck("... nor while the device holds it", t->berr, 0);
    clk(); idle();
    // an acknowledge on the very clock the timer runs out wins
    idle(); start(0x005F8000, true);
    for (int i = 0; i < TMO; i++) clk();
    t->dtack = 1; t->eval();
    ck("an acknowledge on the timeout's own clock: no bus error", t->berr, 0);
    clk(); idle();
    // the timer restarts on the next cycle
    idle(); start(0x00690000, true);
    for (int i = 0; i < TMO; i++) { clk(); }
    ck("a selected device that never answers times out too", t->berr, 1);
    idle();
    idle(); start(0x00690000, true); clk();
    ck("the timer starts again from zero each cycle", t->berr, 0);
    idle();

    printf("LEDs\n");
    ck("the LEDs after reset (all off)", t->led, 0xFF);
    n = run(0x0001FFFE, false, false, true, 0x00FE, &be);
    ck("a write to the ROM ends at once", n, 1);
    ck("... without a bus error", be, 0);
    ck("the LED latch takes D7..0", t->led, 0xFE);
    run(0x0001FFFE, false, true, false, 0x5500, &be);
    ck("an even-byte write leaves the LEDs", t->led, 0xFE);
    run(0x00000000, false, false, true, 0x0080, &be);
    ck("the LEDs from anywhere in the ROM", t->led, 0x80);

    printf("the coprocessor control register\n");
    uint16_t q;
    run(0x005F400E, false, true, true, 0x0040, &be);
    ck("a write at 0x5F400E answers at once", be, 0);
    run(0x005F400E, true, true, true, 0, &be, &q);
    ck("0x5F400E reads back what was written", q, 0x0040);
    run(0x005F400C, true, true, true, 0, &be, &q);
    ck("0x5F400C holds its own value", q, 0x0000);
    run(0x005F400C, false, false, true, 0x0060, &be);
    run(0x005F400C, true, true, true, 0, &be, &q);
    ck("a byte write takes only its lane", q, 0x0060);
    run(0x005F401E, true, true, true, 0, &be, &q);
    ck("the sixteen bytes repeat (0x5F401E = 0x5F400E)", q, 0x0040);
    run(0x005F4000, false, true, true, 0x1111, &be);
    run(0x005F4008, false, true, true, 0x2222, &be);
    run(0x005F4000, true, true, true, 0, &be, &q);
    ck("0x5F4000 and 0x5F4008 are different bytes", q, 0x1111);
    run(0x005F4002, false, true, true, 0x00CD, &be);
    run(0x005F4002, false, true, false, 0xAB77, &be);
    run(0x005F4002, true, true, true, 0, &be, &q);
    ck("an even-byte write leaves the odd byte", q, 0xABCD);
    run(0x005F4002, false, false, true, 0x55EF, &be);
    run(0x005F4002, true, true, true, 0, &be, &q);
    ck("an odd-byte write leaves the even byte", q, 0xABEF);
    ck("cpctl[15:8] out is byte 1 (0x5F4001)", (t->cpctl[0] >> 8) & 0xff, 0x11);
    ck("cpctl byte 15 (0x5F400F) out", (t->cpctl[3] >> 24) & 0xff, 0x40);

    printf("parity control\n");
    ck("parity checking off after reset", t->parity_en, 0);
    n = run(0x005B0000, false, false, true, 0x0001, &be);
    ck("a write to 0x5B0000 completes", be, 0);
    ck("... and enables checking", t->parity_en, 1);
    n = run(0x005B0000, true, true, true, 0, &be);
    ck("a read with no parity error pending is a bus error", be, 1);
    t->parity_err = 1;
    n = run(0x005B0000, true, true, true, 0, &be);
    ck("a read with an error pending completes", be, 0);
    t->parity_err = 0;
    run(0x005B0000, false, false, true, 0x0000, &be);
    ck("writing 0 disables checking", t->parity_en, 0);

    printf("interrupts\n");
    t->irq = 0; t->eval(); ck("no request: IPL 0", t->ipl, 0);
    t->irq = 1 << (1 - 1); t->eval(); ck("the keyboard (level 1)", t->ipl, 1);
    t->irq = (1 << (1 - 1)) | (1 << (6 - 1)); t->eval(); ck("levels 1 and 6: 6", t->ipl, 6);
    t->irq = (1 << (3 - 1)) | (1 << (5 - 1)); t->eval(); ck("levels 3 and 5: 5", t->ipl, 5);
    t->irq = 0x7F; t->eval(); ck("all: 7", t->ipl, 7);
    t->irq = 1 << (7 - 1); t->eval(); ck("NMI alone: 7", t->ipl, 7);
    t->irq = 0; t->eval();

    printf("reset\n");
    t->rst = 1; clk(); t->rst = 0; idle();
    ck("reset turns the LEDs off", t->led, 0xFF);
    run(0x005F400E, true, true, true, 0, &be, &q);
    ck("reset clears the coprocessor control register", q, 0x0000);

    printf("tb_hp340_glue: %d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
