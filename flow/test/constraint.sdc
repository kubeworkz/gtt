create_clock -name clk -period 2000 [get_ports clk]
set_input_delay  -clock clk 100 [get_ports {reset en}]
set_output_delay -clock clk 100 [get_ports {count[*]}]
