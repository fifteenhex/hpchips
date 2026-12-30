# hpchips

SystemVerilog recreations of the logic in HP 9000 Series 300 workstations
that is **HP's own** -- the CPU board's glue, the Topcat display
controller, the HP-HIL keyboard controller as the host sees it, the DIO
identification and control registers of the built-in interfaces --
starting with the **Model 340** (MC68030 + MC68882, 16.67 MHz, DIO-II).
The catalogue parts on the same boards (MC6840 PTM, TMS9914A HP-IB,
INS8250 UART, Am7990 LANCE, MB87030 SCSI) belong in retrochips.

It follows retrochips' (and sunchips') method: a tested synchronous core
per block, a testbench whose every expectation comes from a document, a
mutation suite that proves the testbench can fail, a C model an emulator
can link (`rtlbridge/`), and docs that keep gaps (missing behaviour) apart
from unverified facts (modelled behaviour no document confirms).

## State

| Block        | Function                                                                        | Core | Pads | Pinout | Bridge | Doc                                |
| ------------ | ------------------------------------------------------------------------------- | ---- | ---- | ------ | ------ | ---------------------------------- |
| `hp340_glue` | 340 CPU board: decode, bus error timer, LEDs, coprocessor/parity control, IPL   | yes  | no   | no     | no     | [doc/hp340.md](doc/hp340.md)       |
| `topcat`     | 98544-style display card: Topcat registers, frame buffer, window mover, ID ROM  | yes  | no   | no     | no     | [doc/topcat.md](doc/topcat.md)     |
| `hphil`      | the keyboard controller's (8042's) host protocol, HIL keys, RTC digits          | yes  | --   | --     | no     | [doc/hphil.md](doc/hphil.md)       |
| `hp340_dca`  | the built-in RS-232's DIO registers (98644: ID, interrupt control)              | yes  | no   | no     | no     | [doc/hp340.md](doc/hp340.md)       |
| `hp340_hpib` | the built-in HP-IB's registers (TMS9914A's surround, parallel poll, KBD NMI)    | yes  | no   | no     | no     | [doc/hp340.md](doc/hp340.md)       |
| `hp98265a`   | the 98265A SCSI card's DIO registers (ID, interrupts, WRAP, HCONF; the MB87030) | yes  | no   | no     | no     | [doc/hp98265a.md](doc/hp98265a.md) |
| `hp98620`    | the 98620 DMA controller: two channels, a bus master, B and C registers         | yes  | no   | no     | no     | [doc/hp98620.md](doc/hp98620.md)   |

Testbenches: glue 85 checks, topcat 92, hphil 52, dca 24, hpib 38, hp98265a
41, hp98620 111; mutation suites, every mutant caught: glue 34, topcat 42,
hphil 25, dca 12, hpib 17, hp98265a 21, hp98620 55. `tools/mkdisprom.py` makes the stand-in
display ID/font ROM (`rtl/topcat/hp98544_disprom.hex`).

The smol68k machine that uses them is smol68k `docs/hp340.md` (branch
`intern-hp340-20261222`): the 340 boot ROM reaches "SEARCHING FOR A
SYSTEM" on it in Verilator, and mainline Linux 7.4 (hp300) boots to a
shell. No pin tables: no 340 schematic is on the VM.

[doc/roadmap.md](doc/roadmap.md) says what comes next.

Every figure here is from simulation; nothing has been compared with a real
HP 9000/300.

## Building and testing

Needs `verilator` (5.x) and `yosys`. The documents are in
`/workspace/files/hp300-refs/` (see its README; the larger ones are on
epyc in `~/refs/hp300-refs/`).

```
make check      lint, then every testbench
make mutants    put known defects back; every one must fail its testbench
make area       yosys cell and flop counts
make -C rtlbridge check    the C library and its smoke tests
```

See [AGENTS.md](AGENTS.md) for the procedure.

## Licence

**GNU General Public License version 2 or later** (GPL-2.0-or-later);
see `LICENSE` and the SPDX line in every file. The build skeleton
(`Makefile`, `tb/mutlib.sh`, `rtlbridge/Makefile`) is taken from sunchips
and retrochips, which are GPL-2.0-or-later by the same project. MAME
(BSD-3-Clause), NetBSD (BSD) and Linux (GPL-2.0) are read as references
for what software expects; nothing is copied from them.
