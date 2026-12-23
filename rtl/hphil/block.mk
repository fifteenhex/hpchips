# HP 9000/300 keyboard controller (8042 host protocol). SPDX-License-Identifier: GPL-2.0-or-later
BLOCKS += hphil
SRC_hphil    := $(COMMON) rtl/hphil/hphil.sv
PARAMS_hphil := -GSELFTEST_CLKS=50 -GBUSY_CLKS=4
