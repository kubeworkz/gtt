####################################
# voltage domains
####################################
set_voltage_domain -name {CORE} -power {VDD} -ground {VSS}
####################################
# standard cell grid
####################################
define_pdn_grid -name {grid} -voltage_domains {CORE} -pins {M5}
add_pdn_stripe -grid {grid} -layer {M1} -width {0.064} -pitch {1.792} -offset {0} -followpins
add_pdn_stripe -grid {grid} -layer {M4} -width {0.052} -pitch {8.0} -offset {1.0}
add_pdn_stripe -grid {grid} -layer {M5} -width {0.078} -pitch {8.0} -offset {1.0}
add_pdn_connect -grid {grid} -layers {M1 M4}
add_pdn_connect -grid {grid} -layers {M4 M5}
####################################
# macro grid (SRAM macros: power pins on M4 bands)
####################################
define_pdn_grid -name {CORE_macro_grid} -voltage_domains {CORE} -macro \
  -orient {R0 R180 MX MY} -halo {1.0 1.0 1.0 1.0} -default
add_pdn_stripe -grid {CORE_macro_grid} -layer {M4} -width {0.052} -pitch {8.0} -offset {1.0}
add_pdn_connect -grid {CORE_macro_grid} -layers {M4 M5}
