# HP 9000/340 built-in interfaces: DIO registers. SPDX-License-Identifier: GPL-2.0-or-later
BLOCKS += hp340_dca hp340_hpib
SRC_hp340_dca  := $(COMMON) rtl/hp340_io/hp340_dca.sv
SRC_hp340_hpib := $(COMMON) rtl/hp340_io/hp340_hpib.sv
