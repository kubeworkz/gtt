# Spread all TILE=64 block macros across the floorplan on a 6x6 grid.
# Slot order is permuted so the largest macros land in different rows/columns.

proc tile64_macro_cmp {a b} {
    set wa [[$a getMaster] getWidth]
    set wb [[$b getMaster] getWidth]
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

set macros {}
foreach inst [$block getInsts] {
    if {[[$inst getMaster] isBlock]} {
        lappend macros $inst
    }
}
set macros [lsort -command tile64_macro_cmp $macros]
set count [llength $macros]
set cols 6
set rows 6
if {$count > $cols * $rows} {
    error "tile64_spread: $count macros do not fit on a ${cols}x${rows} grid"
}
set margin 4.0
set cell_w [expr {($x1 - $x0 - 2.0 * $margin) / $cols}]
set cell_h [expr {($y1 - $y0 - 2.0 * $margin) / $rows}]

puts "== spread macro placement: $count macros on ${cols}x${rows} grid =="
set idx 0
foreach inst $macros {
    set w [expr {double([[$inst getMaster] getWidth]) / $dbu}]
    set h [expr {double([[$inst getMaster] getHeight]) / $dbu}]
    set col [expr {$idx % $cols}]
    set row [expr {(($idx / $cols) + ($idx % $cols) * 2) % $rows}]
    set x [expr {$x0 + $margin + $col * $cell_w + ($cell_w - $w) / 2.0}]
    set y [expr {$y0 + $margin + $row * $cell_h + ($cell_h - $h) / 2.0}]
    set x [expr {round($x * 100.0) / 100.0}]
    set y [expr {round($y * 100.0) / 100.0}]
    place_macro -macro_name [$inst getName] -location [list $x $y] -orientation R0
    puts [format "   placed %s (%.1f x %.1f um) at %.2f,%.2f (grid %d,%d)" \
        [$inst getName] $w $h $x $y $col $row]
    incr idx
}
