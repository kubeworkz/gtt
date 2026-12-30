# Place all TILE=64 block macros around the floorplan edges.
# The three large macros go at corners; the small macros spread along the
# four core edges, leaving the center free of macros.

proc tile64_edge_cmp {a b} {
    set wa [[$a getMaster] getWidth]
    set wb [[$b getMaster] getWidth]
    if {$wa > $wb} { return -1 }
    if {$wa < $wb} { return 1 }
    return [string compare [$a getName] [$b getName]]
}

proc edge_spread_x {insts x_start x_end y_origin} {
    global dbu
    set total 0.0
    foreach inst $insts {
        set total [expr {$total + double([[$inst getMaster] getWidth]) / $dbu}]
    }
    set n [llength $insts]
    set gap [expr {($x_end - $x_start - $total) / ($n + 1)}]
    if {$gap < 4.0} {
        error "tile64_edges: horizontal gap $gap too small"
    }
    set x [expr {$x_start + $gap}]
    foreach inst $insts {
        set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
        set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
        set px [expr {round($x * 100.0) / 100.0}]
        set py [expr {round(($y_origin + (22.0 - $h) / 2.0) * 100.0) / 100.0}]
        place_macro -macro_name [$inst getName] -location [list $px $py] -orientation R0
        puts [format "   placed %s (%.1f x %.1f um) at %.2f,%.2f (edge x)" \
            [$inst getName] $w $h $px $py]
        set x [expr {$x + $w + $gap}]
    }
}

proc edge_spread_y {insts y_start y_end x_edge align} {
    global dbu
    set total 0.0
    foreach inst $insts {
        set total [expr {$total + double([[$inst getMaster] getHeight]) / $dbu}]
    }
    set n [llength $insts]
    set gap [expr {($y_end - $y_start - $total) / ($n + 1)}]
    if {$gap < 4.0} {
        error "tile64_edges: vertical gap $gap too small"
    }
    set y [expr {$y_start + $gap}]
    foreach inst $insts {
        set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
        set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
        if {$align eq "right"} {
            set px [expr {$x_edge - $w}]
        } else {
            set px [expr {$x_edge}]
        }
        set px [expr {round($px * 100.0) / 100.0}]
        set py [expr {round($y * 100.0) / 100.0}]
        place_macro -macro_name [$inst getName] -location [list $px $py] -orientation R0
        puts [format "   placed %s (%.1f x %.1f um) at %.2f,%.2f (edge y)" \
            [$inst getName] $w $h $px $py]
        set y [expr {$y + $h + $gap}]
    }
}

set block [ord::get_db_block]
set dbu [[ord::get_db_tech] getDbUnitsPerMicron]
set core [$block getCoreArea]
set x0 [expr {double([$core xMin]) / $dbu}]
set y0 [expr {double([$core yMin]) / $dbu}]
set x1 [expr {double([$core xMax]) / $dbu}]
set y1 [expr {double([$core yMax]) / $dbu}]

set big {}
set small {}
foreach inst [$block getInsts] {
    if {[[$inst getMaster] isBlock]} {
        set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
        if {$w >= 50.0} {
            lappend big $inst
        } else {
            lappend small $inst
        }
    }
}
set big [lsort -command tile64_edge_cmp $big]
set small [lsort -command tile64_edge_cmp $small]
if {[llength $big] != 3 || [llength $small] != 31} {
    error "tile64_edges: expected 3 large and 31 small macros, got [llength $big] and [llength $small]"
}
set margin 4.0
set edge_gap 4.0
set dst [lindex $big 0]
set src_a [lindex $big 1]
set src_b [lindex $big 2]

proc place_big {inst x y label} {
    global dbu
    set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
    set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
    set px [expr {round($x * 100.0) / 100.0}]
    set py [expr {round($y * 100.0) / 100.0}]
    place_macro -macro_name [$inst getName] -location [list $px $py] -orientation R0
    puts [format "   placed %s (%.1f x %.1f um) at %.2f,%.2f (%s corner)" \
        [$inst getName] $w $h $px $py $label]
}

puts "== edge macro placement: [expr {[llength $big] + [llength $small]}] macros =="
set dst_w [expr {double([[$dst getMaster] getWidth]) / $dbu}]
set dst_h [expr {double([[$dst getMaster] getHeight]) / $dbu}]
set src_w [expr {double([[$src_a getMaster] getWidth]) / $dbu}]
set src_h [expr {double([[$src_a getMaster] getHeight]) / $dbu}]
place_big $dst [expr {$x0 + $margin}] [expr {$y0 + $margin}] "bottom-left"
place_big $src_a [expr {$x1 - $margin - $src_w}] [expr {$y0 + $margin}] "bottom-right"
place_big $src_b [expr {$x0 + $margin}] [expr {$y1 - $margin - $src_h}] "top-left"

set bottom [lrange $small 0 9]
set top [lrange $small 10 20]
set left [lrange $small 21 25]
set right [lrange $small 26 30]

edge_spread_x $bottom \
    [expr {$x0 + $margin + $dst_w + $edge_gap}] \
    [expr {$x1 - $margin - $src_w - $edge_gap}] \
    [expr {$y0 + $margin}]
edge_spread_x $top \
    [expr {$x0 + $margin + $src_w + $edge_gap}] \
    [expr {$x1 - $margin}] \
    [expr {$y1 - $margin - 22.0}]
edge_spread_y $left \
    [expr {$y0 + $margin + $dst_h + $edge_gap}] \
    [expr {$y1 - $margin - $src_h - $edge_gap}] \
    [expr {$x0 + $margin}] "left"
edge_spread_y $right \
    [expr {$y0 + $margin + $src_h + $edge_gap}] \
    [expr {$y1 - $margin}] \
    [expr {$x1 - $margin}] "right"
