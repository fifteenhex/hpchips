# HP 9000/340 CPU board glue. SPDX-License-Identifier: GPL-2.0-or-later
BLOCKS += hp340_glue
SRC_hp340_glue    := $(COMMON) rtl/hp340_glue/hp340_glue.sv
PARAMS_hp340_glue := -GBUS_TIMEOUT=10
