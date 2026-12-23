# hphil: the HP 9000/300 keyboard controller, as the CPU sees it

On every Series 300 processor board an Intel 8042 running HP's firmware
does the keyboard (HP-HIL, or the older ITF keyboard), the beeper (an
SN76494), several 10 ms timers and, from the Model 310 on, a battery-backed
real-time clock (Model 310 Processor Board document, p.8, p.21-22). The CPU
sees two registers, data at 0x420001 and command/status at 0x420003,
repeated every 4 bytes through 0x420000-0x42FFFF; software uses 0x428001
and 0x428003. Interrupt level 1; the keyboard's RESET key is the NMI
(level 7, its bit readable in the HP-IB's register 5).

**The 8042's firmware is not on the VM** (MAME's 1820-4784 for the 340's
human interface; the 310's is drawing A-1820-4319-2, not on bitsavers), so
`rtl/hphil/hphil.sv` models its host protocol as software uses it, and
every byte of that is UNVERIFIED. Where each piece comes from:

| Behaviour                                        | Source                                                  |
| ------------------------------------------------ | ------------------------------------------------------- |
| status D0 data waiting, D1 busy                  | NetBSD stand/common/hilreg.h, Linux hilkbd.c            |
| status D7..4 the kind of the waiting byte        | NetBSD hilreg.h (HIL_STATUS 5, HIL_DATA 6, HIL_68K 4)   |
| a cooked key: kind 8 (CTRL+SHIFT), 9, A, B (key) | NetBSD hil.c hilkbd_getc; the boot ROM's table (0x64A6) |
| 0x8E of kind 7 after a reset                     | the boot ROM: it waits for exactly that (0x1534-0x1562) |
| the kind kept in the status after the data read  | the boot ROM reads the status after the data (0x1548)   |
| 0x5C INTON, 0x5D INTOFF, 0xB2 clear the NMI      | NetBSD hilreg.h                                         |
| 0x12 the keyboard language (0x1F US)             | NetBSD hilreg.h, kbdmap.h                               |
| 0xF9 keyboards on the loop (0x01)                | NetBSD hilreg.h, Linux hilkbd.c                         |
| 0xEB/0xFB loop control, 0xFA loop status         | NetBSD hilreg.h                                         |
| 0xA3 the tone, two data bytes                    | NetBSD hilreg.h; the boot ROM (0x6748)                  |
| 0xE0 register pointer, 0xC2 write, 0xC3 read RTC | Linux hp300/config.c                                    |
| 0x11 a configuration byte (answered 0x00)        | the boot ROM asks (0x697E); the value is a guess        |
| 0x05 answered 0x00                               | the boot ROM asks in its NMI path (0x67FE)              |

With 0x11 answered 0x00 the boot ROM takes the keyboard's codes through
its own US table (0x64A6, codes 60 and up: "0.,+123-456*789/E()^1234567890
-=[];',./ opklqwertyuiasdfghjmzxcvbn"; 57 is Return).

The host's side (`h_push`) puts a kind and a byte in the queue, which is
how a testbench or a card's host types. Eight places.

## Gaps

* No HP-HIL link: no devices, no polling, no mouse; keys come from the
  host already cooked.
* The RTC's digits are the host's and do not advance; the 10 ms timers
  (commands 0x31-0x3F's family, and whatever the boot ROM's 0x31 is) and
  the beeper's sound are not modelled (the tone is kept for the host).
* The ITF keyboard's own path.

## Unverified

All of it, as above; and the timing (the self-test report 10 ms after
reset in the machine, a busy bit of 16 clocks after each write).

## Tests

`tb/tb_hphil.cpp`: 52 checks; `tb/mutants-hphil.sh`: 25 of 25 caught.

<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
