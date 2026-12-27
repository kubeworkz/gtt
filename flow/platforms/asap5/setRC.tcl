# Rough wire RC estimates for the synthetic ASAP5 placeholder stack.
# (ohm/um for minimum-width wire, pF/um; NOT extracted from ASAP5.)
set_layer_rc -layer M1 -resistance 1.20e-01 -capacitance 1.50e-01
set_layer_rc -layer M2 -resistance 1.20e-01 -capacitance 1.40e-01
set_layer_rc -layer M3 -resistance 1.20e-01 -capacitance 1.30e-01
set_layer_rc -layer M4 -resistance 8.00e-02 -capacitance 1.20e-01
set_layer_rc -layer M5 -resistance 6.00e-02 -capacitance 1.10e-01
set_layer_rc -layer M6 -resistance 4.00e-02 -capacitance 1.00e-01
set_wire_rc -signal -layer M3
set_wire_rc -clock  -layer M4
