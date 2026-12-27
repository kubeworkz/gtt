# ORFS platform: asap5 (placeholder LEF/LIB views for the predictive ASAP5 PDK)
#
# IMPORTANT: ASAP5 r0p4 has no LEF/LIB/GDS.  Every physical view pointed to
# below lives in pdk/asap5_platform and is SYNTHETIC (see its README).
export PLATFORM = asap5
export PROCESS  = 5

export ASAP5_PDK_DIR ?= $(PLATFORM_DIR)/../../../pdk/asap5_platform

# ---------------------------------------------------------------- Tech / libs
export TECH_LEF = $(ASAP5_PDK_DIR)/lef/asap5_tech.lef
export SC_LEF   = $(ASAP5_PDK_DIR)/lef/asap5_cells.lef
export ADDITIONAL_LEFS = $(ASAP5_PDK_DIR)/macros/lef/asap5_sram_macros.lef
export LIB_FILES = $(ASAP5_PDK_DIR)/lib/asap5_cells_tt.lib \
                   $(ASAP5_PDK_DIR)/macros/lib/asap5_sram_tt.lib
export GDS_FILES =

# ---------------------------------------------------------------- Synthesis
export SYNTH_MINIMUM_KEEP_SIZE ?= 10000
export DONT_USE_CELLS =
export TIEHI_CELL_AND_PORT ?= TIEHI_ASAP5_65t_R Y
export TIELO_CELL_AND_PORT ?= TIELO_ASAP5_65t_R Y
export MIN_BUF_CELL_AND_PORTS ?= BUFx2_ASAP5_65t_R A Y
export ABC_DRIVER_CELL ?= BUFx2_ASAP5_65t_R
export ABC_LOAD_IN_FF ?= 2.0
export LATCH_MAP_FILE ?=
export CLKGATE_MAP_FILE ?=
export ADDER_MAP_FILE ?=

# ---------------------------------------------------------------- Floorplan
export PLACE_SITE = asap5_sc
export MAKE_TRACKS = $(PLATFORM_DIR)/make_tracks.tcl
export GLOBAL_CONNECT_TCL ?= $(PLATFORM_DIR)/global_connect.tcl
export PDN_TCL ?= $(PLATFORM_DIR)/grid_strategy.tcl
export IO_PLACER_H ?= M3
export IO_PLACER_V ?= M4
export PLACE_DENSITY ?= 0.55
export TAPCELL_TCL ?=
export TAP_CELL_NAME ?=

# ---------------------------------------------------------------- Place/CTS
export RTLMP_MIN_CHANNEL_SIZE ?= 20 20

# ---------------------------------------------------------------- Route
export MIN_ROUTING_LAYER = M2
export MIN_CLK_ROUTING_LAYER = M3
export MAX_ROUTING_LAYER = M5
export FASTROUTE_TCL ?= $(PLATFORM_DIR)/fastroute.tcl

# ---------------------------------------------------------------- Finish
export FILL_CELLS ?= FILLx1_ASAP5_65t_R FILLx2_ASAP5_65t_R
export KLAYOUT_TECH_FILE ?= $(PLATFORM_DIR)/asap5.lyt
# No OpenRCX rules exist for the placeholder stack: skip SPEF extraction.
export RCX_RULES ?=
export PWR_NETS_VOLTAGES ?=
export GND_NETS_VOLTAGES ?=
