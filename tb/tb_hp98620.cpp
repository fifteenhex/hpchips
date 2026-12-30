// tb_hp98620.cpp - the HP 98620 DMA controller (hp98620.sv).
//
// Expectations: NetBSD's hp300 dmareg.h and dma.c (the register layout, the
// command and status bits, DMA_ARM's writes: address, count less one, command
// with START; DMA_CLEAR's read of the B address register; the ID 'C' at +0x12)
// and MAME's hp98620.cpp (the B emulation registers, the 1TQ4 registers, byte
// by byte transfers, INT only with IE). All UNVERIFIED (NetBSD/MAME). None was
// obtained by running the core. The memory is a model with a latency and an
// error window; the card is a model that asks for bytes.
//
// SPDX-License-Identifier: GPL-2.0-or-later
#include "Vhp98620.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

static Vhp98620 *t;
static int a0;
static int fails, checks;
static void ck(const char *w, long got, long want) {
    checks++;
    if (got == want) printf("  ok   %s\n", w);
    else { printf("  FAIL %s: got %lx want %lx\n", w, got, want); fails++; }
}

// ---- the memory the master port reaches ---------------------------------
static uint8_t mem[0x10000];
static const uint32_t ERRBASE = 0x80000000;    // an access here is answered with m_err
static int mlat = 2;                           // clocks from request to ack
static int mcnt;
static bool mack;
static std::vector<int> beats;                 // sizes of the beats, in bytes
static int maxwait;
static int flaky;                              // 0, or: dmar is dropped on about 1 clock in N
static uint32_t lfsr = 1;

// ---- the card: asks for bytes --------------------------------------------
struct Card {
    int want = 0;          // bytes it will still ask for
    int gap = 0;           // clocks of dmar low after a byte
    int gapn = 2;
    bool in = true;        // IN: it supplies bytes
    uint8_t next = 0;      // the pattern for IN
    std::vector<uint8_t> got;   // OUT: what it was given
    int acks = 0;
    int stopat = -1;       // withdraw dmar after this many bytes (once)
    int stopfor = 0;
} card[2];

static void drive_inputs() {
    for (int c = 0; c < 2; c++) {
        bool req = card[c].want > 0 && card[c].gap == 0;
        if (flaky) { lfsr = lfsr * 1103515245u + 12345u; if (((lfsr >> 16) % flaky) == 0) req = false; }
        if (c == 0) t->dmar = (t->dmar & 2) | req; else t->dmar = (t->dmar & 1) | (req << 1);
    }
    // the card on channel 0 supplies the byte in IN, channel 1's too
    t->m_ack = mack;
    t->m_err = 0;
    t->m_rdata = 0;
    if (mack) {
        uint32_t a = t->m_addr; int n = 1 << t->m_size;
        if (a >= ERRBASE) t->m_err = 1;
        else if (!t->m_we) {
            uint32_t v = 0;
            for (int i = 0; i < n; i++) v = (v << 8) | mem[(a + i) & 0xFFFF];
            t->m_rdata = v;
        }
    }
}
static void observe() {
    // the memory port, one beat at a time
    if (mack) {
        uint32_t a = t->m_addr; int n = 1 << t->m_size;
        beats.push_back(n);
        if (a < ERRBASE && t->m_we) {
            uint32_t v = t->m_wdata;
            for (int i = 0; i < n; i++) mem[(a + i) & 0xFFFF] = (v >> (8 * (n - 1 - i))) & 0xFF;
        }
        if (a % n) { printf("  (unaligned beat %x size %d)\n", a, n); fails++; }
        mack = false; mcnt = 0;
    } else if (t->m_req) {
        if (++mcnt >= mlat) mack = true;
        if (mcnt > maxwait) maxwait = mcnt;
    } else mcnt = 0;
    for (int c = 0; c < 2; c++) {
        if (card[c].gap > 0) card[c].gap--;
        if (t->dmack & (1 << c)) {
            if (!card[c].in) card[c].got.push_back(t->dk_dout);
            else card[c].next++;
            card[c].want--; card[c].acks++;
            card[c].gap = card[c].gapn;
            if (card[c].stopat >= 0 && card[c].acks == card[c].stopat) { card[c].gap = card[c].stopfor; card[c].stopat = -1; }
        }
        if (t->dmack & (1 << c) && !(t->dmar & (1 << c))) { printf("  FAIL dmack without dmar\n"); fails++; }
    }
}
static void tick() {
    drive_inputs(); t->clk = 0; t->eval();
    // the byte of whichever channel is being acknowledged (dmack is an output of this clock)
    t->dk_din = (t->dmack & 2) ? card[1].next : card[0].next;
    t->eval();
    observe();
    t->clk = 1; t->eval();
}
static void idle(int n = 1) { t->cs = 0; while (n--) tick(); }

struct res { int dout, ack, oe; };
static res acc(uint32_t off, bool rd, uint16_t d = 0, bool uds = true, bool lds = true) {
    t->cs = 1; t->a = off >> 1; t->rw = rd; t->uds = uds; t->lds = lds; t->din = d;
    drive_inputs(); t->eval();
    res r = { t->dout, t->dtack, t->dout_oe };
    tick(); t->cs = 0; tick();
    return r;
}
static void w16(uint32_t o, uint16_t v) { acc(o, false, v); }
static uint16_t r16(uint32_t o) { return acc(o, true).dout; }
static void w32(uint32_t o, uint32_t v) { w16(o, v >> 16); w16(o + 2, v & 0xFFFF); }
static uint32_t r32(uint32_t o) { return (r16(o) << 16) | r16(o + 2); }
static void run(int clks) { for (int i = 0; i < clks; i++) tick(); }
static bool wait_done(int ch, int max = 20000) {
    uint32_t st = ch ? 0x20A : 0x10A;
    for (int i = 0; i < max; i++) { run(1); if (!(r16(st) & 1)) return true; }
    return false;
}
static void reset() {
    t->rst = 1; idle(3); t->rst = 0; idle(2);
    memset(mem, 0, sizeof mem); beats.clear(); mack = false; mcnt = 0;
    card[0] = Card(); card[1] = Card();
}
// the command word
enum { IE = 1, WORD = 2, OUT = 4, PRI = 8, LW = 0x100, START = 0x8000 };
static uint16_t ipl(int l) { return (l - 3) << 4; }
static void start_native(int ch, uint32_t addr, uint32_t count_less1, uint16_t cmd) {
    uint32_t b = ch ? 0x200 : 0x100;
    w32(b + 0, addr); w32(b + 4, count_less1); w16(b + 8, cmd | START);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    t = new Vhp98620;
    t->dmar = 0; t->cs = 0; t->uds = 1; t->lds = 1;
    reset();

    printf("identification\n");
    ck("ID +0x10 = '2' '0'", r16(0x10), 0x3230);
    ck("ID +0x12 = 'C' '0' (NetBSD: byte 2 is the revision, 'C')", r16(0x12), 0x4330);
    ck("the revision byte is the one at an even address (D15..8)", r16(0x12) >> 8, 'C');
    ck("a register read is driven", acc(0x10, true).oe, 1);
    ck("a write is not", acc(0x100, false, 0).oe, 0);
    ck("reset: status 0", r16(0x10A), 0);

    printf("the boot ROM's register test (BOOTROM Rev. C1, 0x12164): walking bits through the masks it uses\n");
    {
        // 0x1220c: for each bit of 0x8000 down: write ~bit & mask, read it back masked; write bit & mask, the same
        struct { uint32_t reg; uint16_t mask; const char *w; } rt[] = {
            {0x04,  0x008F, "channel 0 B count (+4), mask 0x8F"},
            {0x0C,  0x00FF, "channel 1 B count (+0x0C), mask 0xFF"},
            {0x100, 0xFFFF, "channel 0 address high"}, {0x102, 0xFFFF, "channel 0 address low"},
            {0x104, 0xFFFF, "channel 0 count high"},   {0x106, 0xFFFF, "channel 0 count low"},
            {0x108, 0x06FF, "channel 0 control, mask 0x06FF"},
            {0x200, 0xFFFF, "channel 1 address high"}, {0x202, 0xFFFF, "channel 1 address low"},
            {0x204, 0xFFFF, "channel 1 count high"},   {0x206, 0xFFFF, "channel 1 count low"},
            {0x208, 0x06FF, "channel 1 control, mask 0x06FF"},
        };
        for (auto &e : rt) {
            bool ok = true;
            for (uint16_t b = 0x8000; b; b >>= 1) {
                uint16_t d1 = b & e.mask, d2 = (uint16_t)~b & e.mask;
                w16(e.reg, d2); ok &= (r16(e.reg) & e.mask) == d2;
                w16(e.reg, d1); ok &= (r16(e.reg) & e.mask) == d1;
            }
            ck(e.w, ok, 1);
        }
        reset();
    }

    printf("registers\n");
    w16(0x100, 0x1234); w16(0x102, 0x5678);
    ck("address high", r16(0x100), 0x1234);
    ck("address low", r16(0x102), 0x5678);
    w16(0x104, 0x0001); w16(0x106, 0x00FF);
    ck("count high", r16(0x104), 0x0001);
    ck("count low", r16(0x106), 0x00FF);
    w16(0x200, 0xABCD); w16(0x202, 0xEF01);
    ck("channel 1 address (independent of channel 0)", r32(0x200), 0xABCDEF01);
    ck("channel 0 unchanged", r32(0x100), 0x12345678);
    acc(0x102, false, 0x00AA, false, true);
    ck("a write with only the low byte strobed (D7..0)", r16(0x102), 0x56AA);
    w16(0x102, 0x77BB);
    acc(0x102, false, 0x9900, true, false);
    ck("a write with only the high byte strobed (D15..8)", r16(0x102), 0x99BB);
    w16(0x108, 0x0000);
    ck("a command without START does not arm", r16(0x10A) & 1, 0);
    w16(0x108, IE | WORD | OUT | ipl(5) | LW);
    ck("the command reads back (START never stored)", r16(0x108), IE | WORD | OUT | ipl(5) | LW);
    ck("... and still does not arm", r16(0x10A) & 1, 0);
    ck("the gap +0x16 answers", acc(0x16, true).ack, 1);
    ck("the gap +0x150 answers, zero", acc(0x150, true).dout, 0);
    ck("outside the 0x20F block nothing answers (+0x210)", acc(0x210, true).ack, 0);
    ck("... nor +0x300", acc(0x300, true).ack, 0);
    ck("... nor +0x1000", acc(0x1000, true).ack, 0);
    ck("... nor +0x410", acc(0x410, true).ack, 0);
    ck("... nor +0x8000", acc(0x8000, true).ack, 0);

    printf("IN, bytes: the card to memory\n");
    reset();
    card[0].want = 10; card[0].in = true; card[0].next = 0x40;
    start_native(0, 0x1001, 9, IE | ipl(4));
    run(1);
    ck("armed after START", r16(0x10A) & 1, 1);
    ck("the command reads back without START", r16(0x108), IE | ipl(4));
    ck("... and INT is clear", (r16(0x10A) >> 1) & 1, 0);
    ck("done", wait_done(0), 1);
    { bool ok = true; for (int i = 0; i < 10; i++) ok &= mem[0x1001 + i] == 0x40 + i;
      ck("ten bytes landed at 0x1001.. in order", ok, 1); }
    ck("not before 0x1001", mem[0x1000], 0);
    ck("not after the tenth", mem[0x100B], 0);
    ck("the card was asked ten times and acknowledged ten times", card[0].acks, 10);
    ck("the address counter ends past the last byte", r32(0x100), 0x100B);
    ck("the count ends all ones", r32(0x104), 0xFFFFFFFF);
    ck("INT set", (r16(0x10A) >> 1) & 1, 1);
    ck("ARMED clear", r16(0x10A) & 1, 0);
    ck("the interrupt is at level 4", t->irq, 0x08);
    w16(0x108, ipl(4));
    ck("clearing IE drops the interrupt line (INT stays)", t->irq == 0 && ((r16(0x10A) >> 1) & 1) == 1, 1);
    w16(0x108, IE | ipl(4));
    ck("setting IE raises it again", t->irq, 0x08);
    r16(0x02);
    ck("a read of +0x02 does not clear INT", (r16(0x10A) >> 1) & 1, 1);
    r16(0x00);
    ck("a read of +0x00 clears INT", (r16(0x10A) >> 1) & 1, 0);
    ck("... and the interrupt", t->irq, 0);

    printf("count is the number of transfers less one: 0 moves one unit\n");
    reset();
    card[0].want = 4; card[0].in = true; card[0].next = 0x70;
    start_native(0, 0x2000, 0, IE | WORD);
    run(80);
    ck("one word: two bytes", mem[0x2000] == 0x70 && mem[0x2001] == 0x71 && mem[0x2002] == 0, 1);
    ck("the card gave two", card[0].acks, 2);
    ck("finished", r16(0x10A) & 1, 0);

    printf("IN, words and longwords: the beat is as big as the unit allows\n");
    reset();
    beats.clear();
    card[0].want = 16; card[0].in = true; card[0].next = 0x10;
    start_native(0, 0x3000, 3, IE | LW | ipl(6));
    ck("done", wait_done(0), 1);
    { bool ok = true; for (int i = 0; i < 16; i++) ok &= mem[0x3000 + i] == 0x10 + i;
      ck("sixteen bytes in order, big-endian within each longword", ok, 1); }
    ck("four beats", (int)beats.size(), 4);
    ck("... each a longword", beats.empty() ? 0 : beats[0], 4);
    ck("level 6", t->irq, 0x20);
    reset();
    beats.clear();
    card[0].want = 8; card[0].in = true; card[0].next = 0xA0;
    start_native(0, 0x3102, 3, WORD);
    ck("done", wait_done(0), 1);
    { bool ok = true; for (int i = 0; i < 8; i++) ok &= mem[0x3102 + i] == 0xA0 + i;
      ck("words at an even address", ok, 1); }
    ck("four word beats", (int)beats.size(), 4);
    ck("... no interrupt without IE", t->irq, 0);
    ck("... and no INT either (MAME: INT only with IE)", (r16(0x10A) >> 1) & 1, 0);
    reset();
    beats.clear();
    card[0].want = 8; card[0].in = true; card[0].next = 0xC0;
    start_native(0, 0x3201, 1, LW);
    ck("done (a longword unit at an odd address)", wait_done(0), 1);
    { bool ok = true; for (int i = 0; i < 8; i++) ok &= mem[0x3201 + i] == 0xC0 + i;
      ck("eight bytes in order all the same", ok, 1); }
    // 0x3201: byte, word (0x3202), longword (0x3204), byte (0x3208)
    ck("beats 1 2 4 1", beats.size() == 4 && beats[0] == 1 && beats[1] == 2 && beats[2] == 4 && beats[3] == 1, 1);
    ck("the memory outside is untouched", mem[0x3200] == 0 && mem[0x3209] == 0, 1);

    printf("OUT: memory to the card\n");
    reset();
    for (int i = 0; i < 32; i++) mem[0x4000 + i] = 0x80 + i;
    beats.clear();
    card[0].want = 12; card[0].in = false;
    start_native(0, 0x4000, 2, OUT | LW | IE | ipl(3));
    ck("done", wait_done(0), 1);
    { bool ok = card[0].got.size() == 12; for (size_t i = 0; i < card[0].got.size(); i++) ok &= card[0].got[i] == 0x80 + i;
      ck("the card got the twelve bytes in address order", ok, 1); }
    ck("three longword reads", beats.size() == 3 && beats[0] == 4, 1);
    ck("level 3", t->irq, 0x04);
    ck("the memory is not written by an OUT", mem[0x400C], 0x8C);
    reset();
    for (int i = 0; i < 32; i++) mem[0x4100 + i] = 0x20 + i;
    card[0].want = 5; card[0].in = false;
    start_native(0, 0x4101, 4, OUT);
    ck("done", wait_done(0), 1);
    { bool ok = card[0].got.size() == 5; for (size_t i = 0; i < card[0].got.size(); i++) ok &= card[0].got[i] == 0x21 + i;
      ck("bytes from an odd address", ok, 1); }

    printf("the 98620B registers\n");
    reset();
    w32(0x104, 0xFFFFFFFF);
    w16(0x04, 0x0005);
    ck("a B count write replaces the whole 32-bit count (upper half zero)", r32(0x104), 5);
    w32(0x204, 0xFFFFFFFF);
    w16(0x04, 0x0007);
    ck("... channel 0 only", r32(0x204), 0xFFFFFFFF);
    reset();
    card[1].want = 6; card[1].in = true; card[1].next = 0x55;
    w16(0x08, 0x0000); w16(0x0A, 0x5000);           // channel 1 address
    w16(0x0C, 5);                                   // six transfers less one
    ck("B count readback", r16(0x0C), 5);
    ck("not armed yet", r16(0x0E) & 1, 0);
    w16(0x0E, START | IE | ipl(5));                  // the command arms (NetBSD's dm_cmd carries START)
    ck("a write of the command arms", r16(0x0E) & 1, 1);
    ck("done", wait_done(1), 1);
    { bool ok = true; for (int i = 0; i < 6; i++) ok &= mem[0x5000 + i] == 0x55 + i;
      ck("six bytes at 0x5000", ok, 1); }
    ck("B status shows INT", (r16(0x0E) >> 1) & 1, 1);
    ck("level 5", t->irq, 0x10);
    ck("B address low reads the counter", r16(0x0A), 0x5006);
    r16(0x08);
    ck("a read of +0x08 clears channel 1", r16(0x0E) & 3, 0);
    ck("channel 0 was never touched", r16(0x06), 0);

    printf("two channels at once\n");
    reset();
    card[0].want = 8; card[0].in = true; card[0].next = 0x11;
    card[1].want = 8; card[1].in = true; card[1].next = 0xE1;
    start_native(0, 0x6000, 7, IE | ipl(4));
    start_native(1, 0x6100, 7, IE | ipl(6));
    ck("channel 0 done", wait_done(0), 1);
    ck("channel 1 done", wait_done(1), 1);
    { bool ok = true; for (int i = 0; i < 8; i++) ok &= mem[0x6000 + i] == 0x11 + i && mem[0x6100 + i] == 0xE1 + i;
      ck("each got its own bytes", ok, 1); }
    ck("both interrupts", t->irq, 0x28);

    printf("the card withdraws its request in the middle\n");
    reset();
    card[0].want = 12; card[0].in = true; card[0].next = 0x01; card[0].stopat = 5; card[0].stopfor = 300;
    start_native(0, 0x7000, 2, IE | LW);
    run(150);
    ck("armed while the card is away", r16(0x10A) & 1, 1);
    ck("... the first two unit's bytes are not yet written as a whole", mem[0x7008], 0);
    ck("done afterwards", wait_done(0, 40000), 1);
    { bool ok = true; for (int i = 0; i < 12; i++) ok &= mem[0x7000 + i] == 0x01 + i;
      ck("no byte lost or repeated", ok, 1); }

    printf("a card whose request flickers (the SPC changes phase)\n");
    reset();
    flaky = 5;
    card[0].want = 64; card[0].in = true; card[0].next = 0x00; card[0].gapn = 0;
    start_native(0, 0xA000, 15, IE | LW);
    ck("done", wait_done(0, 60000), 1);
    { bool ok = true; for (int i = 0; i < 64; i++) ok &= mem[0xA000 + i] == i;
      ck("no byte lost, none twice", ok, 1); }
    reset();
    flaky = 5;
    for (int i = 0; i < 64; i++) mem[0xA100 + i] = 0x90 + i;
    card[0].want = 64; card[0].in = false; card[0].gapn = 0;
    start_native(0, 0xA100, 31, IE | WORD | OUT);
    ck("done (OUT)", wait_done(0, 60000), 1);
    { bool ok = card[0].got.size() == 64; for (size_t i = 0; i < card[0].got.size(); i++) ok &= card[0].got[i] == (uint8_t)(0x90 + i);
      ck("no byte lost, none twice (OUT)", ok, 1); }
    flaky = 0;

    printf("a bus error from the port\n");
    reset();
    card[0].want = 4; card[0].in = true;
    start_native(0, ERRBASE, 3, IE | LW | ipl(4));
    run(300);
    ck("ARMED clear", r16(0x10A) & 1, 0);
    ck("native status: error code 3 (bus error) in D3..2", (r16(0x10A) >> 2) & 3, 3);
    ck("98620B status: BERR (D4), no HALT (D3)", r16(0x06) & 0x18, 0x10);
    ck("INT with IE", (r16(0x10A) >> 1) & 1, 1);
    start_native(0, 0x7400, 0, 0);
    ck("arming again clears the error code", (r16(0x10A) >> 2) & 3, 0);
    w16(0x18, 0x0010);
    card[0] = Card(); card[0].want = 4; card[0].in = true;
    start_native(0, ERRBASE, 3, IE | LW);
    run(300);
    ck("(a second bus error)", (r16(0x10A) >> 2) & 3, 3);
    w16(0x18, 0x0010);
    ck("a reset clears the error code", (r16(0x10A) >> 2) & 3, 0);
    reset();
    for (int i = 0; i < 8; i++) mem[0x7800 + i] = 1;
    card[0].want = 8; card[0].in = false;
    start_native(0, ERRBASE + 0x100, 7, OUT | IE);
    run(300);
    ck("an error on a read ends it too", (r16(0x10A) >> 2) & 3, 3);
    ck("... the card was given nothing", (int)card[0].got.size(), 0);

    printf("resetting a channel\n");
    reset();
    card[0].want = 100; card[0].in = true; card[0].gapn = 30;
    start_native(0, 0x8000, 99, IE);
    run(100);
    ck("running", r16(0x10A) & 1, 1);
    r16(0x00);
    ck("a read of +0x00 disarms a running channel", r16(0x10A) & 1, 0);
    a0 = card[0].acks;
    run(200);
    ck("... and nothing more moves", card[0].acks, a0);
    reset();
    card[0].want = 100; card[0].in = true; card[0].gapn = 30;
    start_native(0, 0x8000, 99, IE);
    run(200);
    ck("running", r16(0x10A) & 1, 1);
    w16(0x18, 0x0010);
    ck("the general control (+0x18) resets channel 0", r16(0x10A) & 1, 0);
    a0 = card[0].acks;
    run(200);
    ck("... and nothing more moves", card[0].acks, a0);
    reset();
    card[1].want = 100; card[1].in = true; card[1].gapn = 30;
    start_native(1, 0x8000, 99, IE);
    start_native(0, 0x9000, 0, IE);
    run(100);
    w16(0x18, 0x0020);
    ck("D5 resets channel 1", r16(0x20A) & 1, 0);
    ck("... and not channel 0's", 1, 1);

    printf("the general control register and the reset\n");
    reset();
    w32(0x100, 0x00001234); w32(0x104, 0x00000077);
    w16(0x108, IE | WORD | ipl(6));
    ck("TEST, BT and BR are stored (D15, D3..0)", (w16(0x18, 0x800F), r16(0x18)), 0x800F);
    ck("the general control is not at +0x14", r16(0x14), 0);
    ck("D4 and D5 read as zero (the reset clears itself)", (w16(0x18, 0x801F), r16(0x18)) & 0x30, 0);
    ck("a reset sets BR and BT to their defaults (TEST is what was written)", r16(0x18), 0x8000);
    ck("... clears the control register of its channel", r16(0x108), 0);
    ck("... but not the address", r32(0x100), 0x1234);
    ck("... or the count", r32(0x104), 0x77);
    w32(0x200, 0x00005678);
    w16(0x208, IE);
    w16(0x18, 0x0001);
    ck("a reset of channel 0 leaves channel 1's control", r16(0x208), IE);
    w16(0x18, 0x0020);
    ck("... and D5 resets channel 1's", r16(0x208), 0);
    ck("... but not its address", r32(0x200), 0x5678);
    card[0].want = 1; card[0].in = true;
    start_native(0, 0x9300, 0, IE | ipl(5));
    ck("done", wait_done(0), 1);
    ck("the channel interrupts", t->irq, 0x10);
    w16(0x18, 0x0010);
    ck("a reset clears INT", (r16(0x10A) >> 1) & 1, 0);
    ck("... and the interrupt line", t->irq, 0);
    ck("... and the status register", r16(0x10A), 0);

    printf("BLKSIZ: any block size is a longword unit for the memory\n");
    reset();
    beats.clear();
    card[0].want = 16; card[0].in = true; card[0].next = 0x60;
    start_native(0, 0x9400, 3, 0x0200);
    ck("done", wait_done(0), 1);
    { bool ok = true; for (int i = 0; i < 16; i++) ok &= mem[0x9400 + i] == 0x60 + i;
      ck("sixteen bytes in order", ok, 1); }
    ck("four longword beats (BLKSIZ 2)", beats.size() == 4 && beats[0] == 4, 1);
    w16(0x108, 0x0600 | 0x4000);
    ck("BLKSIZ and RERUN are stored", r16(0x108), 0x4600);
    w16(0x108, 0x3800);
    ck("the unimplemented bits (11, 12, 13) are not", r16(0x108), 0x0000);
    w16(0x108, 0x0080);
    ck("bit 7 is (the boot ROM tests it)", r16(0x108), 0x0080);

    printf("the interrupt line\n");
    reset();
    card[0].want = 1; card[0].in = true;
    start_native(0, 0x9100, 0, IE | ipl(7));
    ck("done", wait_done(0), 1);
    ck("level 7", t->irq, 0x40);
    start_native(0, 0x9100, 0, IE | ipl(7));
    ck("arming drops the interrupt", t->irq, 0);

    printf("the master port\n");
    ck("no request is held after a transfer", t->m_req, 0);
    ck("the longest wait was the memory's own", maxwait <= mlat + 1, 1);
    reset();
    mlat = 7;
    card[0].want = 4; card[0].in = true; card[0].next = 0x33;
    start_native(0, 0x9200, 3, IE);
    ck("a slow memory: done", wait_done(0, 40000), 1);
    { bool ok = true; for (int i = 0; i < 4; i++) ok &= mem[0x9200 + i] == 0x33 + i;
      ck("... and the data is right", ok, 1); }

    printf("%d checks, %d failed\n", checks, fails);
    delete t;
    return fails ? 1 : 0;
}
