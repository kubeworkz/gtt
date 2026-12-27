from pathlib import Path
p = Path('flow/openroad.tcl')
lines = p.read_text().splitlines()
BS = chr(92)
for i, l in enumerate(lines):
    if l.startswith('initialize_floorplan -utilization $util'):
        lines[i] = 'initialize_floorplan -utilization [expr {$util * 100.0}] -aspect_ratio $aspect ' + BS
        if lines[i+1].strip().startswith('-core_space'):
            lines.insert(i+2, 'make_tracks')
        break
p.write_text(chr(10).join(lines) + chr(10))
print(chr(10).join(lines[65:70]))
