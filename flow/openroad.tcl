# Generic OpenROAD RTL-to-routed-Design script for the ASAP5 placeholder platform.
#
# Environment variables:
#   NETLIST          synthesized gate-level Verilog (required)
#   TOP              top module name (required)
#   PLATFORM_DIR     pdk/asap5_platform
#   OUT_DIR          output directory
#   CLOCK_PORT       clock port name (default clk)
#   CLOCK_PERIOD     clock period in ns (default 2.0)
#   UTIL             target core utilization 0..1 (default 0.40)
#   ASPECT           core aspect ratio (default 1.0)
#   MACRO_PLACE_TCL  optional Tcl file sourced after floorplan to place macros
#   DO_CTS           "0" to skip clock tree synthesis (default 1)
#   SKIP_HARD        "1" to continue past non-fatal errors (default 0)

proc envdef {name def} {
    if {[info exists ::env($name)] && $::env($name) ne ""} {
        return $::env($name)
    }
    return $def
}

set netlist    [envdef NETLIST ""]
set top        [envdef TOP ""]
set plat       [envdef PLATFORM_DIR ""]
set out        [envdef OUT_DIR "flow/out"]
set clk_port   [envdef CLOCK_PORT "clk"]
set clk_period [envdef CLOCK_PERIOD "2.0"]
set util       [envdef UTIL "0.40"]
set aspect     [envdef ASPECT "1.0"]
set do_cts     [envdef DO_CTS "1"]

if {$netlist eq "" || $top eq "" || $plat eq ""} {
    puts "ERROR: NETLIST, TOP and PLATFORM_DIR must be set"
    exit 1
}
file mkdir $out
file mkdir $out/reports

puts "== read platform =="
read_lef $plat/lef/asap5_tech.lef
read_lef $plat/lef/asap5_cells.lef
read_lef $plat/macros/lef/asap5_sram_macros.lef
read_liberty $plat/lib/asap5_cells_tt.lib
read_liberty $plat/macros/lib/asap5_sram_tt.lib

puts "== read design =="
read_verilog $netlist
link_design $top

puts "== constraints =="
create_clock -name clk -period $clk_period [get_ports $clk_port]
set io_delay [expr {0.10 * $clk_period}]
foreach p [all_inputs] {
    set pn [get_full_name $p]
    if {$pn ne $clk_port} {
        set_input_delay $io_delay -clock clk $p
    }
}
if {[llength [all_outputs]] > 0} {
    set_output_delay $io_delay -clock clk [all_outputs]
    set_load 0.005 [all_outputs]
}
# No output load spec beyond the placeholder lib max_capacitance values.

puts "== floorplan =="
initialize_floorplan -utilization [expr {$util * 100.0}] -aspect_ratio $aspect \
    -core_space 2.0 -site asap5_sc
make_tracks

if {[info exists ::env(MACRO_PLACE_TCL)] && $::env(MACRO_PLACE_TCL) ne ""} {
    puts "== macro placement: $::env(MACRO_PLACE_TCL) =="
    source $::env(MACRO_PLACE_TCL)
    catch {cut_rows}
} else {
    # Auto-place any macros in a row along the bottom-left of the core.
    set block [ord::get_db_block]
    set dbu [[ord::get_db_tech] getDbUnitsPerMicron]
    set insts [$block getInsts]
    set macros {}
    foreach inst $insts {
        set master [$inst getMaster]
        if {[$master isBlock]} {
            lappend macros $inst
        }
    }
    if {[llength $macros] > 0} {
        puts "== auto macro placement: [llength $macros] macros =="
        set x 4.0
        foreach inst $macros {
            set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
            set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
            place_macro -macro_name [$inst getName] -location [list $x 4.0] -orientation R0
            puts "   placed [$inst getName] ([format %.1f $w] x [format %.1f $h] um) at $x,4.0"
            set x [expr {$x + $w + 4.0}]
        }
        cut_rows
    }
}
place_pins -hor_layers M3 -ver_layers M4

puts "== global placement =="
global_placement -density 0.65
estimate_parasitics -placement
detailed_placement
optimize_mirroring
check_placement -verbose
report_design_area
set_wire_rc -signal -layer M3
set_wire_rc -clock -layer M4

if {$do_cts eq "1"} {
    puts "== clock tree synthesis =="
    clock_tree_synthesis -root_buf BUFx2_ASAP5_65t_R \
        -buf_list BUFx2_ASAP5_65t_R -sink_clustering_enable
    set_propagated_clock [all_clocks]
    detailed_placement
    optimize_mirroring
}

puts "== fillers =="
if {[catch {filler_placement "FILLx1_ASAP5_65t_R FILLx2_ASAP5_65t_R"} msg]} {
    puts "filler_placement failed ($msg); trying addFiller"
    catch {addFiller -cell "FILLx2_ASAP5_65t_R FILLx1_ASAP5_65t_R"}
}
# Re-insert filler cells so the design has no gaps left by CTS.

puts "== global route =="
set_routing_layers -signal M2-M6 -clock M2-M6
global_route -guide_file $out/routes.guide -congestion_iterations 50 -verbose
set_propagated_clock [all_clocks]
estimate_parasitics -global_routing

puts "== detailed route =="
detailed_route -output_drc $out/5_route_drc.rpt -verbose 1

puts "== reports =="
catch {report_wns > $out/reports/wns.txt}
catch {report_tns > $out/reports/tns.txt}
catch {report_checks -path_delay max -fields {slew cap input_pins nets fanout} > $out/reports/setup.rpt}
catch {report_checks -path_delay min > $out/reports/hold.rpt}
catch {report_power > $out/reports/power.rpt}
catch {report_design_area > $out/reports/area.rpt}
catch {report_clock_skew > $out/reports/skew.txt}

puts "== write outputs =="
write_def $out/routed.def
write_verilog $out/routed.v

puts "== done: $top =="
exit 0
