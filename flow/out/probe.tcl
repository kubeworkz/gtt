set plat pdk/asap5_platform
read_lef $plat/lef/asap5_tech.lef
read_lef $plat/lef/asap5_cells.lef
read_lef $plat/macros/lef/asap5_sram_macros.lef
read_liberty $plat/lib/asap5_cells_tt.lib
read_liberty $plat/macros/lib/asap5_sram_tt.lib
read_verilog flow/out/synth.v
link_design demo
puts "TRACK: [lsort [info commands *track*]]"
puts "MACRO: [lsort [info commands *macro*]]"
puts "ROW: [lsort [info commands *row*]]"
puts "SIZE: [lsort [info commands *size*]]"
puts "INST: [lsort [info commands *inst*]]"
catch {make_tracks -help} m; puts "make_tracks help: $m"
