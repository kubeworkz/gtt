###############################################################################
# Created by write_sdc
###############################################################################
current_design counter
###############################################################################
# Timing Constraints
###############################################################################
create_clock -name clk -period 2000.0000 [get_ports {clk}]
set_input_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {en}]
set_input_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {reset}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[0]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[1]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[2]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[3]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[4]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[5]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[6]}]
set_output_delay 100.0000 -clock [get_clocks {clk}] -add_delay [get_ports {count[7]}]
###############################################################################
# Environment
###############################################################################
###############################################################################
# Design Rules
###############################################################################
