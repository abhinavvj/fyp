`timescale 1ns / 1ps

module tb_mac_accel_top_lsbs2;
    tb_mac_accel_top #(.APPROX_MODE(2), .APPROX_LSBS(2)) u_tb();
endmodule

module tb_mac_accel_top_lsbs3;
    tb_mac_accel_top #(.APPROX_MODE(2), .APPROX_LSBS(3)) u_tb();
endmodule

module tb_mac_accel_top_lsbs4;
    tb_mac_accel_top #(.APPROX_MODE(2), .APPROX_LSBS(4)) u_tb();
endmodule

module tb_mac_accel_top_lsbs5;
    tb_mac_accel_top #(.APPROX_MODE(2), .APPROX_LSBS(5)) u_tb();
endmodule

module tb_mac_accel_top_lsbs6;
    tb_mac_accel_top #(.APPROX_MODE(2), .APPROX_LSBS(6)) u_tb();
endmodule

module tb_mac_accel_top_A3;
    tb_mac_accel_top #(.APPROX_MODE(1), .APPROX_LSBS(3)) u_tb();
endmodule

module tb_mac_accel_top_A4;
    tb_mac_accel_top #(.APPROX_MODE(1), .APPROX_LSBS(4)) u_tb();
endmodule

module tb_mac_accel_top_A5;
    tb_mac_accel_top #(.APPROX_MODE(1), .APPROX_LSBS(5)) u_tb();
endmodule

module tb_mac_accel_top_A6;
    tb_mac_accel_top #(.APPROX_MODE(1), .APPROX_LSBS(6)) u_tb();
endmodule