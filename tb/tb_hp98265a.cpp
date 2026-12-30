// tb_hp98265a.cpp - the HP 98265A SCSI card's DIO registers (hp98265a.sv).
//
// Expectations: the DIO Bus Specification (5955-7669, 4.3: register 1 the
// ID, a write to it a card reset clearing IE; register 3 IE D7, IR D6,
// level D5..4 with 01 = level 4), NetBSD hp98265reg.h for the card's own
// (register 3 D3..0 the DMA controls, WRAP's bits, HCONF, the SPC at
// +0x21 with A4..1 its A3..0), the boot ROM's ID strings (0x07 = SCSI S
// 32). None was obtained by running the core.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vhp98265a.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static Vhp98265a *t;
static int fails, checks;
static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}
static void clk() { t->clk = 0; t->eval(); t->clk = 1; t->eval(); }
static void idle() { t->cs = 0; t->eval(); clk(); }
struct res { int dout, ack, rd, wr, a, hrst; };
static res acc(uint32_t off, bool rd, uint8_t d = 0, bool lds = true) {
    t->cs = 1; t->a = off >> 1; t->rw = rd; t->lds = lds; t->din = d; t->eval();
    res r = { t->dout, t->dtack, t->s_rd, t->s_wr, t->s_a, t->s_hrst };
    clk(); idle();
    return r;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vhp98265a;
    t->s_intr = 0; t->s_dout = 0x5A; t->scsi_db = 0x3C; t->s_dreq = 0; t->dmack = 0;
    t->rst = 1; idle(); t->rst = 0; idle();

    ck("ID 0x07 (HP98265, SCSI S 32)", acc(0x01, true).dout, 0x07);
    ck("register 3 after reset: IE 0, level 4", acc(0x03, true).dout, 0x10);
    ck("HCONF: termination power, parity, address 7", acc(0x07, true).dout, 0x88);
    ck("... the address the drivers take: ~HCONF & 7", (~acc(0x07, true).dout) & 7, 7);
    acc(0x03, false, 0x8F);
    ck("IE and the DMA bits set", acc(0x03, true).dout, 0x9F);
    ck("... the DMA bits out", t->dma, 0xF);
    acc(0x03, false, 0x80);
    t->s_intr = 1;
    ck("IR follows the SPC's INTR", acc(0x03, true).dout, 0xD0);
    t->eval();
    ck("IE and INTR: the interrupt", t->irq, 1);
    acc(0x03, false, 0x00);
    ck("IE clear: no interrupt", t->irq, 0);
    ck("... but IR still reads", acc(0x03, true).dout & 0x40, 0x40);
    t->s_intr = 0;
    acc(0x05, false, 0xCF);
    ck("WRAP drives REQ ACK BSY MSG C/D I/O", t->wrap, 0x3F);
    acc(0x05, false, 0x41);
    ck("... ACK and I/O", t->wrap, 0x11);
    ck("a WRAP read is the data lines", acc(0x05, true).dout, 0x3C);
    acc(0x03, false, 0x83);
    res r = acc(0x01, false, 0x00);
    ck("a write to register 1 resets the SPC", r.hrst, 1);
    ck("... clears IE and DMA", acc(0x03, true).dout, 0x10);
    ck("... and WRAP", t->wrap, 0);
    ck("no reset otherwise", acc(0x01, true).hrst, 0);
    r = acc(0x21, true);
    ck("+0x21 is the SPC", r.rd, 1);
    ck("... register 0 (BDID)", r.a, 0);
    ck("... its data", r.dout, 0x5A);
    r = acc(0x2D, true);
    ck("+0x2D is SPC register 6 (SSTS)", r.a, 6);
    r = acc(0x3F, false, 0x33);
    ck("+0x3F is SPC register 15", r.a, 15);
    ck("... a write strobes it", r.wr, 1);
    ck("... not as a read", r.rd, 0);
    {
        int n = 0;
        t->cs = 1; t->a = 0x35 >> 1; t->rw = 1; t->lds = 1;
        for (int i = 0; i < 4; i++) { t->eval(); n += t->s_rd; clk(); }
        idle();
        ck("a long cycle strobes the SPC once (one DREG byte)", n, 1);
    }
    r = acc(0x20, true, 0, false);
    ck("an even byte does not strobe the SPC", r.rd, 0);
    ck("... but is acknowledged", r.ack, 1);
    r = acc(0x1021, true);
    ck("the SPC repeats through the 64 KiB (+0x1021)", r.rd, 1);
    ck("+0x09 is no register", acc(0x09, true).dout, 0xFF);

    // ---- DMA: DREQ out as DMAR0/1 by DE0/DE1, DMACK0/1 in as the SPC's DACK ----
    acc(0x03, false, 0x00);
    t->s_dreq = 1; t->dmack = 3; t->eval();
    ck("DE bits clear: no DMAR", t->dmar, 0);
    ck("... and no DACK for either channel's acknowledge", t->s_dack, 0);
    acc(0x03, false, 0x01); t->eval();
    ck("DE0: DMAR0 follows DREQ", t->dmar, 1);
    t->s_dreq = 0; t->eval();
    ck("... and drops with it", t->dmar, 0);
    t->s_dreq = 1; t->dmack = 1; t->eval();
    ck("DE0: DMACK0 is DACK", t->s_dack, 1);
    t->dmack = 2; t->eval();
    ck("DE0: DMACK1 is not", t->s_dack, 0);
    t->dmack = 0; t->eval();
    ck("no DMACK, no DACK", t->s_dack, 0);
    acc(0x03, false, 0x02); t->eval();
    ck("DE1: DMAR1 follows DREQ", t->dmar, 2);
    t->dmack = 2; t->eval();
    ck("DE1: DMACK1 is DACK", t->s_dack, 1);
    t->dmack = 1; t->eval();
    ck("DE1: DMACK0 is not", t->s_dack, 0);
    acc(0x03, false, 0x03); t->eval();
    ck("both enabled: both DMARs", t->dmar, 3);
    acc(0x03, false, 0x0C); t->eval();
    ck("DMA32 and DMAIN alone do not request", t->dmar, 0);
    t->s_dreq = 0; t->dmack = 0; t->eval();

    printf("%d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
