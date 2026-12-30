# Macro placement for the reduced-cell TILE=64 black-box experiment.
# Two block macros (sfpu, fpu_matmul) and the large SRAM macros go to
# corners/edges; the 31 small SRAM macros form one row along the top edge.

proc bb_place {inst x y label} {
    global dbu
    set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
    set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
    set px [expr {round($x * 100.0) / 100.0}]
    set py [expr {round($y * 100.0) / 100.0}]
    place_macro -macro_name [$inst getName] -location [list $px $py] -orientation R0
    puts [format "   placed %s (%.1f x %.1f um) at %.2f,%.2f (%s)" \
        [$inst getName] $w $h $px $py $label]
}

proc bb_width {inst} {
    global dbu
    return [expr {double([[$inst getMaster] getWidth]) / $dbu}]
}

proc bb_height {inst} {
    global dbu
    return [expr {double([[$inst getMaster] getHeight]) / $dbu}]
}

proc bb_cmp {a b} {
    set wa [bb_width $a]
    set wb [bb_width $b]
    if {$wa > $wb} { return -1 }
    if {$wa < $wb} { return 1 }
    return [string compare [$a getName] [$b getName]]
}

set block [ord::get_db_block]
set dbu [[ord::get_db_tech] getDbUnitsPerMicron]
set core [$block getCoreArea]
set x0 [expr {double([$core xMin]) / $dbu}]
set y0 [expr {double([$core yMin]) / $dbu}]
set x1 [expr {double([$core xMax]) / $dbu}]
set y1 [expr {double([$core yMax]) / $dbu}]

set sfpu {}
set fpu {}
set dst {}
set src_a {}
set src_b {}
set small {}
foreach inst [$block getInsts] {
    if {![[$inst getMaster] isBlock]} { continue }
    set master [$inst getMaster]
    set mname [$master getName]
    set w [bb_width $inst]
    if {$mname eq "sfpu"} {
        set sfpu $inst
    } elseif {$mname eq "fpu_matmul"} {
        set fpu $inst
    } elseif {$w >= 140.0} {
        set dst $inst
    } elseif {$w >= 90.0} {
        if {$src_a eq ""} { set src_a $inst } else { set src_b $inst }
    } else {
        lappend small $inst
    }
}
if {$sfpu eq "" || $fpu eq "" || $dst eq "" || $src_a eq "" || $src_b eq ""} {
    error "tile64_bb: missing expected large/block macros"
}
if {[llength $small] != 31} {
    error "tile64_bb: expected 31 small macros, got [llength $small]"
}
set small [lsort -command bb_cmp $small]

set margin 4.0
set edge_gap 4.0
set sh [bb_height $sfpu]
set fw [bb_width $fpu]

puts "== TILE=64 black-box macro placement: [expr {[llength $small] + 5}] macros =="
bb_place $sfpu [expr {$x0 + $margin}] [expr {$y0 + $margin}] "bottom-left"
bb_place $fpu [expr {$x1 - $margin - $fw}] [expr {$y0 + $margin}] "bottom-right"
set dst_h [bb_height $dst]
bb_place $dst [expr {$x0 + $margin}] [expr {$y1 - $margin - $dst_h}] "top-left"
set sa_w [bb_width $src_a]
set sa_h [bb_height $src_a]
bb_place $src_a [expr {$x1 - $margin - $sa_w}] [expr {$y1 - $margin - $sa_h}] "top-right"
bb_place $src_b [expr {$x0 + $margin}] [expr {$y0 + $margin + $sh + 16.0}] "left edge"

set row_h 0.0
foreach inst $small {
    set h [bb_height $inst]
    if {$h > $row_h} { set row_h $h }
}
set row_y [expr {$y1 - $margin - $row_h}]
set row_x0 [expr {$x0 + $margin + [bb_width $dst] + $edge_gap}]
set row_x1 [expr {$x1 - $margin - $sa_w - $edge_gap}]
set total 0.0
foreach inst $small { set total [expr {$total + [bb_width $inst]}] }
set n [llength $small]
set gap [expr {($row_x1 - $row_x0 - $total) / ($n + 1)}]
if {$gap < 1.0} {
    error "tile64_bb: top row gap $gap too small"
}
set x [expr {$row_x0 + $gap}]
foreach inst $small {
    bb_place $inst $x $row_y "top row"
    set x [expr {$x + [bb_width $inst] + $gap}]
}
