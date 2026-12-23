#!/usr/bin/env python3
"""mkdisprom.py - a stand-in display ID/font ROM for a 98544-style card.

The card's own ROM (a 2764, 1818-1999 on the 98544) is not on the VM. This
one carries what the HP 9000/340 boot ROM (Rev. C1) reads from a display
card, in the layout its code reads it (boot ROM addresses below), and a
font taken from a public-domain console font. ROM byte i is at card
address 2*i + 1 (the ROM is on D7..0).

  0x01        primary ID 0x39 (bit-mapped display; NetBSD GRFHWID), bit 5
              set: the frame buffer address comes from 0x5D (0x5E6C)
  0x05-0x13   frame buffer and display width and height, movep words
              (NetBSD diofbreg.h; the ROM's 0x5E02, 0x5E16)
  0x15        secondary ID 2 (Topcat; NetBSD GID_TOPCAT)
  0x23        the register initialisation list (0x5384..0x5460):
              records of flags (D7 last, D6 long words, D0 poll), count-1,
              a target offset word, then the data words
  0x33        a second list (0x546A): 0, none
  0x3B        the font directory (0x5EB4): count, then type 1 entries
              with the font's offset (NetBSD ite FONTROM)
  0x5B        planes; 0x5D the address of the frame buffer address byte
  0x85        card initialisation code (0x7CC6): 0, none
  the last word: makes the checksum good (0x4ECE: the one's complement
              sum of the odd-address words, the byte at 3 left out, plus
              one, is 0)

usage: mkdisprom.py FONT.psf[.gz] OUT.hex [OUT.bin]
SPDX-License-Identifier: GPL-2.0-or-later
"""
import gzip
import sys

SIZE = 0x2000
rom = bytearray(SIZE)


def put(addr, v):
    assert addr & 1 and addr < 2 * SIZE, hex(addr)
    rom[addr >> 1] = v & 0xff


def putw(addr, v):
    put(addr, v >> 8)
    put(addr + 2, v)


def psf_glyphs(path):
    """{codepoint: 16 rows} from a PSF1 8x16 font with a Unicode table."""
    d = open(path, 'rb').read()
    if d[:2] == b'\x1f\x8b':
        d = gzip.decompress(d)
    assert d[:2] == b'\x36\x04', 'not a PSF1 font'
    mode, h = d[2], d[3]
    assert h == 16, 'height %d' % h
    n = 512 if mode & 1 else 256
    glyphs = [d[4 + i * h:4 + (i + 1) * h] for i in range(n)]
    out = {}
    if mode & 2:
        p = 4 + n * h
        g = 0
        while g < n and p + 1 < len(d):
            u = d[p] | d[p + 1] << 8
            p += 2
            if u == 0xFFFF:
                g += 1
            elif u == 0xFFFE:
                while p + 1 < len(d) and (d[p] | d[p + 1] << 8) != 0xFFFF:
                    p += 2
            elif u not in out:
                out[u] = glyphs[g]
    else:
        out = {i: glyphs[i] for i in range(n)}
    return out


# ---- identification ----
put(0x01, 0x39)
putw(0x05, 1024)
putw(0x09, 1024)
putw(0x0d, 1024)
putw(0x11, 768)
put(0x15, 2)
put(0x5b, 1)
putw(0x85, 0)

# ---- the register initialisation list (Topcat offsets, topcat.sv) ----
INIT = 0x0121
putw(0x23, INIT)
putw(0x33, 0)
TC_INIT = [
    (0x4088, 0x0100),  # wen: plane 0 written
    (0x408c, 0x0100),  # ren: plane 0 read
    (0x4090, 0x0100),  # fben
    (0x40ea, 0x0300),  # prr: copy
    (0x4080, 0x0100),  # nblank: plane 0 shown
]
a = INIT
for i, (reg, val) in enumerate(TC_INIT):
    put(a, 0x80 if i == len(TC_INIT) - 1 else 0)
    put(a + 2, 0)
    putw(a + 4, reg)
    putw(a + 8, val)
    a += 12
FBADDR = 0x0181
assert a <= FBADDR
putw(0x5d, FBADDR)
put(FBADDR, 0x20)          # the frame buffer at 0x20 << 16

# ---- the font ----
FDIR = 0x0201
putw(0x3b, FDIR)
put(FDIR, 1)
put(FDIR + 2, 1)
FONT = 0x0301
putw(FDIR + 4, FONT)
H, W, FIRST, LAST = 16, 8, 0x00, 0xff
put(FONT + 0, H)
put(FONT + 2, W)
put(FONT + 4, 0)
put(FONT + 6, FIRST)
put(FONT + 8, LAST)
gl = psf_glyphs(sys.argv[1])
blank = bytes(16)
a = FONT + 10
for c in range(FIRST, LAST + 1):
    g = gl.get(c, blank) if 0x20 <= c < 0x7f or c >= 0xa0 else blank
    for r in range(H):
        put(a, g[r])
        a += 2

# ---- the checksum ----
def onesum(r):
    s = 0
    for k in range(0, SIZE, 2):
        w = (r[k] << 8) | (0 if k == 0 else r[k + 1])
        s += w
        s = (s & 0xffff) + (s >> 16)
    return s


FIX = SIZE - 2
assert a <= 2 * FIX
rom[FIX] = rom[FIX + 1] = 0
fix = (0xffff - onesum(rom)) & 0xffff
rom[FIX], rom[FIX + 1] = fix >> 8, fix & 0xff
assert onesum(rom) == 0xffff

with open(sys.argv[2], 'w') as f:
    f.write('// hp98544_disprom.hex - a stand-in display ID/font ROM, made by\n')
    f.write('// tools/mkdisprom.py from console-setup Lat15-Fixed16 (public domain).\n')
    f.write('// SPDX-License-Identifier: GPL-2.0-or-later\n')
    for b in rom:
        f.write('%02x\n' % b)
if len(sys.argv) > 3:
    open(sys.argv[3], 'wb').write(rom)
