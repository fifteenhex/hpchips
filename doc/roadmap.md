# Roadmap

The first machine is the **HP 9000/340** (Model 340 Service Manual,
98571-90030, Nov 1988), so that smol68k's 68030 build boots its boot ROM
(Rev. C1) to "SEARCHING FOR A SYSTEM" -- reached 23 Dec 2026 in Verilator
(smol68k `docs/hp340.md`).

| Step | Block                                                                 | State                                     |
| ---- | --------------------------------------------------------------------- | ----------------------------------------- |
| 1    | the CPU board glue (`hp340_glue`)                                     | done                                      |
| 2    | Topcat (`topcat`) with a stand-in display ID/font ROM                 | done, one plane                           |
| 3    | the keyboard controller's host side (`hphil`)                         | done, a protocol model (no 8042 firmware) |
| 4    | the DIO registers of the RS-232 and HP-IB (`hp340_dca`, `hp340_hpib`) | done                                      |
| 5    | the TMS9914A (retrochips), so the boot ROM's HP-IB test passes        | next                                      |
| 6    | C bridges (`rtlbridge/`) for qemu-apollo's hp9000-340                 | not started                               |
| 7    | the 98620-style DMA controller at 0x500000                            | not started                               |
| 8    | the colour Topcat (98545/98543: four planes, the Nereid colour map)   | not started                               |
| 9    | the 380/425 (DIO-II, the 68040, the 400's SGC and 8042 HIL)           | not started                               |

Blocked on documents: the Topcat ERS (A-1FH2-2001-7), the 8042 firmware
listing (A-1820-4319-2), the "ERS for Bobcat Standard Cell Components"
(A-5958-4363-1, the 310's U65/U66), any 340 schematic.

<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
