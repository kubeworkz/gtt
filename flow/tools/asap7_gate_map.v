// Generic Yosys gate map for the 7 nm ASAP7-derived placeholder prototype.
// Maps internal Yosys gate cells to ASAP7 RVT standard cells.
// The ASAP7 library has no MUX2 cell, so $_MUX_ uses INV + 2 AND + OR.

module \$_AND_ (A, B, Y);
  input A, B;
  output Y;
  AND2x2_ASAP7_75t_R u_cell (.A(A), .B(B), .Y(Y));
endmodule

module \$_OR_ (A, B, Y);
  input A, B;
  output Y;
  OR2x2_ASAP7_75t_R u_cell (.A(A), .B(B), .Y(Y));
endmodule

module \$_XOR_ (A, B, Y);
  input A, B;
  output Y;
  XOR2x1_ASAP7_75t_R u_cell (.A(A), .B(B), .Y(Y));
endmodule

module \$_XNOR_ (A, B, Y);
  input A, B;
  output Y;
  XNOR2x1_ASAP7_75t_R u_cell (.A(A), .B(B), .Y(Y));
endmodule

module \$_NAND_ (A, B, Y);
  input A, B;
  output Y;
  NAND2x1_ASAP7_75t_R u_cell (.A(A), .B(B), .Y(Y));
endmodule

module \$_NOR_ (A, B, Y);
  input A, B;
  output Y;
  NOR2x1_ASAP7_75t_R u_cell (.A(A), .B(B), .Y(Y));
endmodule

module \$_NOT_ (A, Y);
  input A;
  output Y;
  INVx1_ASAP7_75t_R u_cell (.A(A), .Y(Y));
endmodule

module \$_BUF_ (A, Y);
  input A;
  output Y;
  BUFx2_ASAP7_75t_R u_cell (.A(A), .Y(Y));
endmodule

module \$_ANDNOT_ (A, B, Y);
  input A, B;
  output Y;
  wire Bn;
  INVx1_ASAP7_75t_R u_inv (.A(B), .Y(Bn));
  AND2x2_ASAP7_75t_R u_and (.A(A), .B(Bn), .Y(Y));
endmodule

module \$_ORNOT_ (A, B, Y);
  input A, B;
  output Y;
  wire Bn;
  INVx1_ASAP7_75t_R u_inv (.A(B), .Y(Bn));
  OR2x2_ASAP7_75t_R u_or (.A(A), .B(Bn), .Y(Y));
endmodule

module \$_MUX_ (A, B, S, Y);
  input A, B, S;
  output Y;
  wire Sn, an, bn;
  INVx1_ASAP7_75t_R u_inv (.A(S), .Y(Sn));
  AND2x2_ASAP7_75t_R u_a (.A(A), .B(Sn), .Y(an));
  AND2x2_ASAP7_75t_R u_b (.A(B), .B(S), .Y(bn));
  OR2x2_ASAP7_75t_R u_o (.A(an), .B(bn), .Y(Y));
endmodule
