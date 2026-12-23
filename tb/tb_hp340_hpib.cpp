// tb_hp340_hpib.cpp - the built-in HP-IB's registers (hp340_hpib.sv).
//
// Expectations: the Model 310 Processor Board document (A-98561-66512-9
// p.19-21: register 3 INT D6 read only, DE D0 read/write; register 5 read
// only, SYS, AC (low = controller in charge), KBD NMI; register 7 IE D7,
// IR D6, writing 0 to IR clears it; register 9 the mask, HD7 = DIO8; an
// interrupt on level 3 from the TMS9914A or a parallel poll response),
// the bit positions of register 5 and the ID being MAME's (UNVERIFIED),
// and the boot ROM's test (0x578: (register 3 & 0xC1) == 0x80 before and
// after writing 0x7E). None was obtained by running the core.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vhp340_hpib.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static Vhp340_hpib *t;
static int fails, checks;
static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
static void idle() { t->cs = 0; t->eval(); clk(); }
struct res { int dout, ack, ccs, crs; };
static res acc(uint32_t off, bool rd, uint8_t d = 0, bool lds = true) {
    t->cs = 1; t->a = off >> 1; t->rw = rd; t->lds = lds; t->din = d; t->eval();
    res r = { t->dout, t->dtack, t->c_cs, t->c_rs };
    clk(); idle();
    return r;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vhp340_hpib;
    t->sys = 1; t->c_int = 0; t->c_cic = 0; t->ppoll = 0; t->dio = 0; t->kbd_nmi = 0; t->c_dout = 0xA5;
    t->rst = 1; idle(); t->rst = 0; idle();

    ck("ID (MAME's 0x80)", acc(0x01, true).dout, 0x80);
    ck("register 3: present (& 0xC1 == 0x80, ROM 0x578)", acc(0x03, true).dout & 0xC1, 0x80);
    acc(0x03, false, 0x7E);
    ck("... still after writing 0x7E", acc(0x03, true).dout & 0xC1, 0x80);
    acc(0x03, false, 0x01);
    ck("DE set", acc(0x03, true).dout & 0x01, 1);
    ck("... drives de", t->de, 1);
    acc(0x03, false, 0x00);
    ck("DE clear", t->de, 0);
    t->c_int = 1;
    ck("INT reads in D6", acc(0x03, true).dout & 0x40, 0x40);
    t->eval();
    ck("INT is interrupt level 3", t->irq3, 1);
    acc(0x03, false, 0x00);
    ck("INT cannot be written away", acc(0x03, true).dout & 0x40, 0x40);
    t->c_int = 0;

    int r5 = acc(0x05, true).dout;
    ck("register 5: SYS (D0) with the switch on", r5 & 1, 1);
    ck("register 5: AC high when not in charge", r5 & 0x40, 0x40);
    ck("register 5: no keyboard NMI", r5 & 4, 0);
    t->c_cic = 1;
    ck("AC low when the TMS9914A is in charge", acc(0x05, true).dout & 0x40, 0);
    t->kbd_nmi = 1;
    ck("KBD NMI in D2", acc(0x05, true).dout & 4, 4);
    t->sys = 0;
    ck("SYS off", acc(0x05, true).dout & 1, 0);
    acc(0x05, false, 0x00);
    ck("register 5 cannot be written", acc(0x05, true).dout & 4, 4);
    t->kbd_nmi = 0; t->sys = 1;

    printf("parallel poll\n");
    ck("register 7 after reset", acc(0x07, true).dout, 0x00);
    acc(0x09, false, 0x04);
    ck("the mask reads back", acc(0x09, true).dout, 0x04);
    acc(0x07, false, 0x80);
    t->ppoll = 1; t->dio = 0x08; clk(); idle();
    ck("a response on an unwatched line: nothing", acc(0x07, true).dout & 0x40, 0);
    t->dio = 0x04; clk(); idle();
    ck("a response on a watched line: IR", acc(0x07, true).dout, 0xC0);
    t->eval();
    ck("... and level 3", t->irq3, 1);
    t->dio = 0x00; t->ppoll = 0; clk();
    acc(0x07, false, 0x80);
    t->ppoll = 0; t->dio = 0x04; clk(); idle();
    ck("a watched line outside a parallel poll: nothing", acc(0x07, true).dout & 0x40, 0);
    t->ppoll = 1; clk(); idle();
    t->dio = 0x00; t->ppoll = 0; clk();
    ck("IR stays after the response goes", acc(0x07, true).dout & 0x40, 0x40);
    acc(0x07, false, 0xC0);
    ck("writing IR = 1 leaves it", acc(0x07, true).dout & 0x40, 0x40);
    acc(0x07, false, 0x80);
    ck("writing IR = 0 clears it", acc(0x07, true).dout & 0x40, 0);
    t->eval();
    ck("... and the interrupt", t->irq3, 0);
    acc(0x07, false, 0x00);
    t->ppoll = 1; t->dio = 0x04; clk(); idle();
    ck("IE clear: no IR", acc(0x07, true).dout & 0x40, 0);
    t->ppoll = 0; t->dio = 0;

    printf("the TMS9914A\n");
    res r = acc(0x11, true);
    ck("+0x11 is the controller's register 0", r.ccs, 1);
    ck("... RS 0", r.crs, 0);
    ck("... its data", r.dout, 0xA5);
    r = acc(0x1F, false, 0x12);
    ck("+0x1F is register 7", r.crs, 7);
    r = acc(0x8017, true);
    ck("repeated through the 64 KiB (+0x8017 = register 3)", r.crs, 3);
    ck("... selected", r.ccs, 1);
    r = acc(0x12, true, 0, false);
    ck("an even byte does not strobe it", r.ccs, 0);
    ck("every access is acknowledged", r.ack, 1);

    printf("reset\n");
    acc(0x03, false, 0x01); acc(0x07, false, 0x80); acc(0x09, false, 0xFF);
    t->rst = 1; idle(); t->rst = 0; idle();
    ck("reset clears DE", t->de, 0);
    ck("... IE", acc(0x07, true).dout, 0x00);
    ck("... and the mask", acc(0x09, true).dout, 0x00);

    printf("tb_hp340_hpib: %d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
