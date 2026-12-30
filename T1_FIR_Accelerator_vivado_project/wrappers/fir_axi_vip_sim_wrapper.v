//Copyright 1986-2022 Xilinx, Inc. All Rights Reserved.
//Copyright 2022-2026 Advanced Micro Devices, Inc. All Rights Reserved.
//--------------------------------------------------------------------------------
//Tool Version: Vivado v.2026.2 (lin64) Build 6713330 Sat Nov 07 07:29:37 UTC 2026
//Date        : Wed Dec 30 12:38:11 2026
//Host        : LAPTOP-EQUK02LG running 64-bit Ubuntu 24.04.5 LTS
//Command     : generate_target fir_axi_vip_sim_wrapper.bd
//Design      : fir_axi_vip_sim_wrapper
//Purpose     : IP block netlist
//--------------------------------------------------------------------------------
`timescale 1 ps / 1 ps

module fir_axi_vip_sim_wrapper
   (clk_in1_0,
    ext_reset_in_0);
  input clk_in1_0;
  input ext_reset_in_0;

  wire clk_in1_0;
  wire ext_reset_in_0;

  fir_axi_vip_sim fir_axi_vip_sim_i
       (.clk_in1_0(clk_in1_0),
        .ext_reset_in_0(ext_reset_in_0));
endmodule
