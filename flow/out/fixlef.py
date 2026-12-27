from pathlib import Path
import re
p = Path('pdk/asap5_platform/lef/asap5_tech.lef')
s = p.read_text()
# extract LAYER blocks
blocks = re.findall(r'LAYER (\w+)\n(.*?)END \1\n', s, re.S)
lay = {n: body for n, body in blocks}
order = ['M1','V1','M2','V2','M3','V3','M4','V4','M5','V5','M6']
head = s[:s.index('LAYER M1')]
via_start = s.index('VIA VIA1')
tail = s[s.index('SITE asap5_sc'):]
layers = ''.join(f'LAYER {n}\n{lay[n]}END {n}\n\n' for n in order)
vias = s[via_start:s.index('SITE asap5_sc')]
# reorder via layer entries to metal, metal, cut like asap7
def fixvia(m):
    name, body = m.group(1), m.group(2)
    entries = re.findall(r'  LAYER (\w+) ; RECT ([^;]+) ;\n', body)
    metals = [e for e in entries if e[0].startswith('M')]
    cuts = [e for e in entries if e[0].startswith('V')]
    out = f'VIA {name}\n'
    for n, r in metals + cuts:
        out += f'  LAYER {n} ; RECT {r} ;\n'
    out += f'END {name}\n\n'
    return out
vias = re.sub(r'VIA (\w+) DEFAULT\n(.*?)END \1\n\n', lambda m: fixvia(m).replace(f'VIA {m.group(1)}', f'VIA {m.group(1)} DEFAULT').replace(f'END {m.group(1)}', f'END {m.group(1)}'), vias, flags=re.S)
p.write_text(head + layers + vias + tail)
print("rewritten")
