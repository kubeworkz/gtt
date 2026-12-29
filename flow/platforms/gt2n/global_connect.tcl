# 2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT valid for sign-off or tape-out.
# Global connections for GT2N designs. The PDN script defines the
# BPR/BM1/BM2 backside grid.
add_global_connection -net {vdd} -inst_pattern {.*} -pin_pattern {^vdd$} -power
add_global_connection -net {vss} -inst_pattern {.*} -pin_pattern {^vss$} -ground
