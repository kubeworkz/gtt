# Generic OpenROAD RTL-to-routed-Design script for the placeholder platforms.
#
# Environment variables:
#   NETLIST          synthesized gate-level Verilog (required)
#   TOP              top module name (required)
#   PLATFORM_DIR     pdk/asap5_platform (default), pdk/asap7_platform or pdk/gt2n_platform
#   PLATFORM_TYPE    asap5 (default), asap7 (7 nm prototype) or gt2n (2 nm prototype); prototypes are not for sign-off
#   OUT_DIR          output directory
#   CLOCK_PORT       clock port name (default clk)
#   CLOCK_PERIOD     clock period in ns (default 2.0)
#   UTIL             target core utilization 0..1 (default 0.40)
#   ASPECT           core aspect ratio (default 1.0)
#   MACRO_PLACE_TCL  optional Tcl file sourced after floorplan to place macros
#   EXTRA_LEF        optional space-separated extra LEF files (experiments)
#   EXTRA_LIB        optional space-separated extra Liberty files (experiments)
#   STOP_AFTER       "placement" to stop after detailed placement legalization
#   DO_CTS           "0" to skip clock tree synthesis (default 1)
#   DO_FILL          "0" to skip fillers before routing (default 1)
#   FILL_AFTER_ROUTE "1" to add fillers after detailed route (default 0)
#   GPL_DENSITY      global placement target density (default 0.65)
#   SKIP_HARD        "1" to continue past non-fatal errors (default 0)

proc envdef {name def} {
    if {[info exists ::env($name)] && $::env($name) ne ""} {
        return $::env($name)
    }
    return $def
}

proc add_fillers {cells} {
    if {[catch {filler_placement $cells} msg]} {
        puts "filler_placement failed ($msg); trying addFiller"
        catch {addFiller -cell $cells}
    }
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
set do_fill    [envdef DO_FILL "1"]
set fill_after_route [envdef FILL_AFTER_ROUTE "0"]
set gpl_density [envdef GPL_DENSITY "0.65"]
set platform_type [envdef PLATFORM_TYPE "asap5"]
set threads    [envdef THREADS "4"]
set stop_after [envdef STOP_AFTER ""]
if {[catch {set_thread_count $threads} msg]} {
    puts "set_thread_count $threads failed ($msg)"
}

if {$netlist eq "" || $top eq "" || $plat eq ""} {
    puts "ERROR: NETLIST, TOP and PLATFORM_DIR must be set"
    exit 1
}
file mkdir $out
file mkdir $out/reports

if {$platform_type eq "asap7"} {
    puts "== read platform: 7 nm ASAP7-derived placeholder (NOT valid for ASAP5 sign-off) =="
    read_lef $plat/lef/asap7_tech_1x_201209.lef
    read_lef $plat/lef/asap7sc7p5t_28_R_1x_220121a.lef
    read_lef $plat/macros/lef/asap7_sram_macros_placeholder.lef
    foreach lib {
        asap7sc7p5t_AO_RVT_TT_nldm_211120.lib.gz
        asap7sc7p5t_INVBUF_RVT_TT_nldm_220122.lib.gz
        asap7sc7p5t_OA_RVT_TT_nldm_211120.lib.gz
        asap7sc7p5t_SIMPLE_RVT_TT_nldm_211120.lib.gz
        asap7sc7p5t_SEQ_RVT_TT_nldm_220123.lib
    } {
        read_liberty $plat/lib/NLDM/$lib
    }
    read_liberty $plat/macros/lib/asap7_sram_macros_placeholder_tt.lib
    set core_site asap7sc7p5t
    set pin_h_layer M4
    set pin_v_layer M5
    set cts_buf BUFx2_ASAP7_75t_R
    set filler_cells "FILLERxp5_ASAP7_75t_R FILLER_ASAP7_75t_R"
    set route_min M1
    set route_max M7
} elseif {$platform_type eq "gt2n"} {
    puts "== read platform: 2 nm GT2N-derived placeholder (NOT valid for sign-off or tape-out) =="
    read_lef $plat/lef/gt2_tech.lef
    read_lef $plat/lef/gt2_6t_w31_lvt.lef
    read_lef $plat/macros/lef/gt2n_sram_macros_placeholder.lef
    read_liberty $plat/lib/gt2_6t_w31_lvt_tt_0p7v25c.lib
    read_liberty $plat/macros/lib/gt2n_sram_macros_placeholder_tt.lib
    set core_site gt2_6t
    set pin_h_layer M2
    set pin_v_layer M3
    set cts_buf gt2_6t_buf_x4_w31_lvt
    set filler_cells "gt2_6t_filler_w31_lvt"
    set route_min M2
    set route_max M5
} else {
    puts "== read platform =="
    read_lef $plat/lef/asap5_tech.lef
    read_lef $plat/lef/asap5_cells.lef
    read_lef $plat/macros/lef/asap5_sram_macros.lef
    read_liberty $plat/lib/asap5_cells_tt.lib
    read_liberty $plat/macros/lib/asap5_sram_tt.lib
    set core_site asap5_sc
    set pin_h_layer M3
    set pin_v_layer M4
    set cts_buf BUFx2_ASAP5_65t_R
    set filler_cells "FILLx1_ASAP5_65t_R FILLx2_ASAP5_65t_R"
    set route_min M1
    set route_max M6
}

# Optional extra macro abstracts for experiments (space-separated lists).
foreach f [envdef EXTRA_LEF ""] {
    puts "== extra LEF: $f =="
    read_lef $f
}
foreach f [envdef EXTRA_LIB ""] {
    puts "== extra Liberty: $f =="
    read_liberty $f
}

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

if {$platform_type eq "gt2n"} {
    puts "== GT2N placeholder global connections =="
    source flow/platforms/gt2n/global_connect.tcl
    global_connect
}

puts "== floorplan =="
initialize_floorplan -utilization [expr {$util * 100.0}] -aspect_ratio $aspect \
    -core_space 2.0 -site $core_site
if {$platform_type eq "asap7"} {
    source flow/platforms/asap7/make_tracks.tcl
} else {
    make_tracks
}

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
        if {$platform_type eq "gt2n"} {
            # Size-aware packing for the GT2N estimated predictive macros.
            # Rows start on a row-boundary y and wrap at the core right edge.
            # All margins, gaps and macro heights are multiples of 1.008 um,
            # so every macro rail stays on a row-boundary y band.
            set macro_x0 4.032
            set macro_y0 4.032
            set macro_gap 2.016
            set core_r [$block getCoreArea]
            set core_xmax [expr {double([$core_r xMax]) / $dbu}]
            set macro_limit [expr {$core_xmax - 2.016}]
            set x $macro_x0
            set y $macro_y0
            set row_h 0.0
            foreach inst $macros {
                set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
                set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
                if {$x > $macro_x0 && $x + $w > $macro_limit} {
                    set x $macro_x0
                    set y [expr {$y + $row_h + $macro_gap}]
                    set row_h 0.0
                }
                place_macro -macro_name [$inst getName] -location [list $x $y] -orientation R0
                puts "   placed [$inst getName] ([format %.3f $w] x [format %.3f $h] um) at $x,$y"
                if {$h > $row_h} { set row_h $h }
                set x [expr {$x + $w + $macro_gap}]
            }
        } else {
            set macro_x0 4.0
            set macro_y0 4.0
            set macro_gap 4.0
            set macro_break 999
            set macro_row_y $macro_y0
            set x $macro_x0
            set y $macro_y0
            set macro_idx 0
            foreach inst $macros {
                set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
                set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
                if {$macro_idx >= $macro_break} {
                    set y $macro_row_y
                    if {$macro_idx == $macro_break} { set x $macro_x0 }
                }
                place_macro -macro_name [$inst getName] -location [list $x $y] -orientation R0
                puts "   placed [$inst getName] ([format %.1f $w] x [format %.1f $h] um) at $x,$y"
                incr macro_idx
                set x [expr {$x + $w + $macro_gap}]
            }
        }
        cut_rows
    }
}
if {$platform_type eq "gt2n"} {
    puts "== GT2N placeholder tap cells =="
    source flow/platforms/gt2n/tapcell.tcl
    global_connect
    puts "== GT2N placeholder backside power grid =="
    source flow/platforms/gt2n/pdn.tcl
    pdngen
}

place_pins -hor_layers $pin_h_layer -ver_layers $pin_v_layer

puts "== global placement =="
global_placement -density $gpl_density
estimate_parasitics -placement
detailed_placement
optimize_mirroring
check_placement -verbose
report_design_area
if {$stop_after eq "placement"} {
    puts "FLOW_STOP_AFTER=placement"
    write_def $out/placed.def
    exit 0
}

if {$platform_type eq "gt2n"} {
    source flow/platforms/gt2n/setRC.tcl
} else {
    set_wire_rc -signal -layer M3
    set_wire_rc -clock -layer M4
}

if {$do_cts eq "1"} {
    puts "== clock tree synthesis =="
    clock_tree_synthesis -root_buf $cts_buf \
        -buf_list $cts_buf -sink_clustering_enable
    set_propagated_clock [all_clocks]
    detailed_placement
    optimize_mirroring
}

puts "== fillers =="
if {$do_fill eq "1"} {
    add_fillers $filler_cells
} elseif {$fill_after_route eq "1"} {
    puts "filler placement deferred until after detailed route"
} else {
    puts "filler placement skipped (DO_FILL=0)"
}
if {$platform_type eq "gt2n"} {
    puts "== GT2N placeholder final power connections =="
    global_connect
}

puts "== global route =="
set_routing_layers -signal ${route_min}-${route_max} -clock ${route_min}-${route_max}
global_route -guide_file $out/routes.guide -congestion_iterations 50 -verbose
set_propagated_clock [all_clocks]
estimate_parasitics -global_routing

puts "== detailed route =="
set route_ok 1
if {[catch {detailed_route -output_drc $out/5_route_drc.rpt -verbose 1} route_err]} {
    set route_ok 0
    puts "FLOW_WARNING: detailed route did not complete: $route_err"
    puts "FLOW_WARNING: see $out/openroad.log for DRT messages."
}
puts "FLOW_DETAILED_ROUTE=$route_ok"

if {$do_fill eq "0" && $fill_after_route eq "1"} {
    puts "== fillers after detailed route =="
    add_fillers $filler_cells
    if {$platform_type eq "gt2n"} {
        puts "== GT2N placeholder final power connections (after fillers) =="
        global_connect
    }
}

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
