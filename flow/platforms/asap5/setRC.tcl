# Rough wire RC estimates for the synthetic ASAP5 placeholder stack.
# Units follow set_layer_rc (kohm/um-class resistance, fF/um-class
# capacitance as used by the asap7 platform). NOT extracted from ASAP5.
set_layer_rc -layer M1 -resistance 9.0e-02 -capacitance 2.0e-04
set_layer_rc -layer M2 -resistance 7.0e-02 -capacitance 1.8e-04
set_layer_rc -layer M3 -resistance 6.0e-02 -capacitance 1.6e-04
set_layer_rc -layer M4 -resistance 5.0e-02 -capacitance 1.5e-04
set_layer_rc -layer M5 -resistance 4.0e-02 -capacitance 1.4e-04
set_layer_rc -layer M6 -resistance 3.0e-02 -capacitance 1.2e-04
set_wire_rc -signal -layer M3
set_wire_rc -clock  -layer M4
