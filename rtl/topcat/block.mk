# Topcat display card (98544 style). SPDX-License-Identifier: GPL-2.0-or-later
BLOCKS += topcat
SRC_topcat    := $(COMMON) rtl/topcat/topcat.sv
# small: a 64 x 16 frame buffer, a 64 x 8 picture in an 80 x 12 raster
PARAMS_topcat := -GROM_FILE='"tb/topcat_test.hex"' -GFBW=64 -GFBH=16 -GHACT=64 -GHTOT=80 -GVACT=8 -GVTOT=12 -GHSYNC_AT=68 -GHSYNC_W=4 -GVSYNC_AT=9 -GVSYNC_W=1
AREA_ONLY += topcat_full
SRC_topcat_full := $(SRC_topcat)
TOP_topcat_full := topcat
