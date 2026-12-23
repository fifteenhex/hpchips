# Roadmap

The first machine is the **HP 9000/340** (Model 340 Service Manual,
98571-90030, Nov 1988), so that smol68k's 68030 build boots its boot ROM
(Rev. C1) to "SEARCHING FOR A SYSTEM".

| Step | Block | Why |
| ---- | ----- | --- |
| 1 | the CPU board glue: decode of the internal I/O space, the DIO bus timer, LEDs, interrupt levels | every access the ROM makes goes through it |
| 2 | Topcat (98544 mono, 1024 x 768) with a stand-in display ID/font ROM | the ROM's console; the card ROM is not on the VM |
| 3 | the HP-HIL controller's host side (the 8042's firmware as the ROM uses it) | "Keyboard" and every keystroke |
| 4 | the DIO registers of the built-in RS-232 (98644) and HP-IB | the ROM identifies them before use |

<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
