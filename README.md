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

| Block | Function | Core | Pads | Pinout | Bridge | Doc |
| ----- | -------- | ---- | ---- | ------ | ------ | --- |

(none yet)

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
