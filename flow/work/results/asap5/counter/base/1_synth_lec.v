module counter (clk,
    en,
    reset,
    count);
 input clk;
 input en;
 input reset;
 output [7:0] count;

 wire _00_;
 wire _01_;
 wire _02_;
 wire _03_;
 wire _04_;
 wire _05_;
 wire _06_;
 wire _07_;
 wire _08_;
 wire _09_;
 wire _10_;
 wire _11_;
 wire _12_;
 wire _13_;
 wire _14_;
 wire _15_;
 wire _16_;
 wire _17_;
 wire _18_;
 wire _19_;
 wire _20_;
 wire _21_;
 wire _22_;
 wire _23_;
 wire _24_;
 wire _25_;
 wire _26_;
 wire _27_;
 wire _28_;
 wire _29_;
 wire _30_;
 wire _31_;
 wire _32_;

 INVx1_ASAP5_65t_R _33_ (.A(reset),
    .Y(_08_));
 AND2x1_ASAP5_65t_R _34_ (.A(count[6]),
    .B(_08_),
    .Y(_09_));
 NOR2xp33_ASAP5_65t_R _35_ (.A(count[6]),
    .B(reset),
    .Y(_10_));
 AND2x1_ASAP5_65t_R _36_ (.A(en),
    .B(count[0]),
    .Y(_11_));
 AND2x1_ASAP5_65t_R _37_ (.A(count[1]),
    .B(count[2]),
    .Y(_12_));
 AND2x1_ASAP5_65t_R _38_ (.A(_11_),
    .B(_12_),
    .Y(_13_));
 AND2x1_ASAP5_65t_R _39_ (.A(count[3]),
    .B(count[4]),
    .Y(_14_));
 AND2x1_ASAP5_65t_R _40_ (.A(count[5]),
    .B(_14_),
    .Y(_15_));
 AND2x1_ASAP5_65t_R _41_ (.A(_13_),
    .B(_15_),
    .Y(_16_));
 MUX2x1_ASAP5_65t_R _42_ (.A(_09_),
    .B(_10_),
    .S(_16_),
    .Y(_00_));
 AND2x1_ASAP5_65t_R _43_ (.A(count[5]),
    .B(_08_),
    .Y(_17_));
 NOR2xp33_ASAP5_65t_R _44_ (.A(count[5]),
    .B(reset),
    .Y(_18_));
 AND2x1_ASAP5_65t_R _45_ (.A(_13_),
    .B(_14_),
    .Y(_19_));
 MUX2x1_ASAP5_65t_R _46_ (.A(_17_),
    .B(_18_),
    .S(_19_),
    .Y(_01_));
 AND2x1_ASAP5_65t_R _47_ (.A(count[4]),
    .B(_08_),
    .Y(_20_));
 NOR2xp33_ASAP5_65t_R _48_ (.A(count[4]),
    .B(reset),
    .Y(_21_));
 AND2x1_ASAP5_65t_R _49_ (.A(count[3]),
    .B(_13_),
    .Y(_22_));
 MUX2x1_ASAP5_65t_R _50_ (.A(_20_),
    .B(_21_),
    .S(_22_),
    .Y(_02_));
 XOR2x1_ASAP5_65t_R _51_ (.A(count[3]),
    .B(_13_),
    .Y(_23_));
 AND2x1_ASAP5_65t_R _52_ (.A(_08_),
    .B(_23_),
    .Y(_03_));
 NAND2xp5_ASAP5_65t_R _53_ (.A(count[1]),
    .B(_11_),
    .Y(_24_));
 XNOR2x1_ASAP5_65t_R _54_ (.A(count[2]),
    .B(_24_),
    .Y(_25_));
 AND2x1_ASAP5_65t_R _55_ (.A(_08_),
    .B(_25_),
    .Y(_04_));
 XOR2x1_ASAP5_65t_R _56_ (.A(count[1]),
    .B(_11_),
    .Y(_26_));
 AND2x1_ASAP5_65t_R _57_ (.A(_08_),
    .B(_26_),
    .Y(_05_));
 XOR2x1_ASAP5_65t_R _58_ (.A(en),
    .B(count[0]),
    .Y(_27_));
 AND2x1_ASAP5_65t_R _59_ (.A(_08_),
    .B(_27_),
    .Y(_06_));
 AND2x1_ASAP5_65t_R _60_ (.A(count[7]),
    .B(_08_),
    .Y(_28_));
 NOR2xp33_ASAP5_65t_R _61_ (.A(count[7]),
    .B(reset),
    .Y(_29_));
 AND2x1_ASAP5_65t_R _62_ (.A(count[5]),
    .B(count[6]),
    .Y(_30_));
 AND2x1_ASAP5_65t_R _63_ (.A(_14_),
    .B(_30_),
    .Y(_31_));
 AND2x1_ASAP5_65t_R _64_ (.A(_13_),
    .B(_31_),
    .Y(_32_));
 MUX2x1_ASAP5_65t_R _65_ (.A(_28_),
    .B(_29_),
    .S(_32_),
    .Y(_07_));
 DFFHQNx1_ASAP5_65t_R \count[0]$_SDFFE_PP0P_  (.D(_06_),
    .CK(clk),
    .Q(count[0]));
 DFFHQNx1_ASAP5_65t_R \count[1]$_SDFFE_PP0P_  (.D(_05_),
    .CK(clk),
    .Q(count[1]));
 DFFHQNx1_ASAP5_65t_R \count[2]$_SDFFE_PP0P_  (.D(_04_),
    .CK(clk),
    .Q(count[2]));
 DFFHQNx1_ASAP5_65t_R \count[3]$_SDFFE_PP0P_  (.D(_03_),
    .CK(clk),
    .Q(count[3]));
 DFFHQNx1_ASAP5_65t_R \count[4]$_SDFFE_PP0P_  (.D(_02_),
    .CK(clk),
    .Q(count[4]));
 DFFHQNx1_ASAP5_65t_R \count[5]$_SDFFE_PP0P_  (.D(_01_),
    .CK(clk),
    .Q(count[5]));
 DFFHQNx1_ASAP5_65t_R \count[6]$_SDFFE_PP0P_  (.D(_00_),
    .CK(clk),
    .Q(count[6]));
 DFFHQNx1_ASAP5_65t_R \count[7]$_SDFFE_PP0P_  (.D(_07_),
    .CK(clk),
    .Q(count[7]));
endmodule
