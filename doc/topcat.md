# Topcat: a 98544-style monochrome display card

`rtl/topcat/topcat.sv` is a whole display card of the kind the Model 340M
has (98544, "HR Monochrome, 1024 by 768", Service Manual p.44): the Topcat
display controller with one plane of frame buffer, the card's display ID
ROM, and its ID and interrupt registers. It sits at the internal display
address (0x560000, frame buffer 0x200000).

## Sources

* **Monochrome Display Card Theory of Operation** (A-5958-4356-9, the
  98542/98544 card): the address decode (2.1: registers 1 and 3 at
  0x560000-0x560003, the ID ROM 0x560004-0x563FFF, the Topcat chip
  0x564000-0x565FFF, the frame buffer 0x200000-0x2FFFFF), DTACK for every
  access in the space "whether or not valid data is returned" (2.2), a
  write to register 1 is a soft reset that clears the interrupt register
  (3.1), the interrupt register's level bits and enable (ch. 4), the
  planes the card lacks reading zero (2.1.5).
* **Colour Display Card Theory of Operation** (A-5958-4362-9): the frame
  buffer is "1024 pixels across" with each pixel a byte, planes as bits;
  it names the Topcat ERS (A-1FH2-2001-7) for the chip itself -- **not on
  the VM**.
* NetBSD (`hp300/dev/topcatreg.h`, `diofbreg.h`, `stand/common/ite_tc.c`,
  `ite_subr.c`): the Topcat's register offsets, the window mover, the
  replacement rules, the ID ROM's header and font layout. Read, not
  copied; **everything taken from it is unverified**.
* The 340 boot ROM: how it reads the ID ROM (the checksum at 0x4ECE, the
  initialisation list at 0x5384, the font at 0x5DBA/0x5F34).

## The card

| Address           | Read                                | Write                          |
| ----------------- | ----------------------------------- | ------------------------------ |
| 0x560001          | the ID ROM's first byte (0x39)      | soft reset: interrupt register |
| 0x560003          | IE D7, request D6, level D5..3      | IE, level                      |
| 0x560005-0x563FFF | the ID ROM, byte n at 0x560001 + 2n | nothing                        |
| 0x564000-0x565FFF | the Topcat (below)                  | the Topcat                     |
| 0x200000-0x2FFFFF | a pixel per byte, plane 0 = D0 (D8) | the same, through the rules    |

Even bytes in the ROM's space read 0xFF. 0x566000-0x56FFFF (a colour
card's colour map) is acknowledged, as the whole space is (2.2), and reads
0: nothing drives the bus there (UNVERIFIED; Linux's hpfb polls 0x566002
bit 2 on every Topcat and dies on a bus error there).

## The Topcat's registers (UNVERIFIED: NetBSD's offsets)

| Offset | Name           | Here                                                        |
| ------ | -------------- | ----------------------------------------------------------- |
| 0x4040 | vblank         | D8: the raster is below the picture                         |
| 0x4044 | busy           | D15..8: a window move is running (one bit per plane)        |
| 0x4048 | vtrace_request | D8: interrupt at the start of vertical blank                |
| 0x404C | move_request   | D8: interrupt when a window move ends                       |
| 0x4080 | nblank         | planes displayed                                            |
| 0x4088 | wen            | planes written                                              |
| 0x408C | ren            | planes read                                                 |
| 0x4090 | fben           | frame buffer write enable                                   |
| 0x409C | wmove          | a write starts a move on the planes in D15..8; a read is the busy planes, as 0x4044 does (HP-UX polls here) |
| 0x40EA | prr            | the replacement rule of CPU writes                          |
| 0x40EE | wmrr           | the window mover's rule (D7..0)                             |
| 0x40F2 | source_x       | 16 bits; also source_y 0x40F6, dest_x 0x40FA, dest_y 0x40FE |
| 0x4102 | wwidth         | 16 bits; wheight 0x4106                                     |

A rule r combines source s and destination d as r[{!s, !d}]: 0 clear, 3
copy, 6 xor, 12 copy inverted, 15 set, as NetBSD's RR_* constants and the
X11 GX codes they are. A CPU write reads its destination first when the
rule needs it. The window mover copies a rectangle a pixel at a time
(three clocks a pixel, two when the rule ignores the destination), from
the far end when the destination overlaps to the right or below, and
holds the frame buffer while it runs: a CPU access waits.

## The ID ROM: a stand-in

The card's own ROM (1818-1999) is not on the VM. `tools/mkdisprom.py`
makes one that carries what the boot ROM reads, in the layout its code
reads it, into `rtl/topcat/hp98544_disprom.hex`; the font is the
public-domain console-setup Lat15-Fixed16 (8 x 16):

| Offset (card address) | Contents                                                            |
| --------------------- | ------------------------------------------------------------------- |
| 0x01                  | 0x39: bit-mapped display; bit 5: the frame buffer address from 0x5D |
| 0x05..0x13            | frame buffer 1024 x 1024, display 1024 x 768 (movep words)          |
| 0x15                  | 2: Topcat                                                           |
| 0x23                  | the initialisation list: wen, ren, fben, prr = copy, nblank         |
| 0x33                  | 0: no second list                                                   |
| 0x3B                  | the font directory: one entry of type 1                             |
| 0x5B                  | 1 plane; 0x5D: where the frame buffer's address byte is (0x20)      |
| 0x85                  | 0: no initialisation code for the boot ROM to run                   |
| the last word         | makes the checksum the boot ROM computes (0x4ECE) good              |

The initialisation list is the boot ROM's (0x5384): records of flags (D7
last, D6 long words, D0 poll a bit), count - 1, a target offset, data
words. A real card's list programs the Topcat's video timing, which this
model does not have (a gap).

## The raster

One pixel per `pix_en`, MAME's 98544 timing by default (1408 x 795 total,
1024 x 768 shown; UNVERIFIED), `pixel` = lit, `de`, `hsync`, `vsync`. A
second port (`dbg_addr`, `dbg_pixel`) lets a host read the frame buffer
for screenshots.

## Gaps

* One plane; no colour map (the 98545/98543's Nereid), no 1280 x 1024.
* The Topcat's video timing registers, the cursor (`curon` and its
  position), blink, the alternate frame: stored where written, not acted
  on.
* The real ID ROM, its font and its initialisation list.

## Unverified

Every Topcat register offset and meaning, the replacement rule encoding,
whether CPU writes go through `prr`, the window mover's direction rule and
its speed, the raster timing, the reset values (everything 0, both rules
copy), the interrupt register's bit positions (D7 IE, D6 request, D5..3
level: MAME's reading), what 0x566000-0x56FFFF reads on a mono card (0),
and that the two rule registers are per plane, a write reaching only the
planes `wen` enables (what Linux's hpfb_fillrect assumes: it writes `wmrr`
twice, once for the colour's planes and once for the others).

## Tests

`tb/tb_topcat.cpp`: 92 checks; `tb/mutants-topcat.sh`: 42 of 42 caught.

<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
