
`timescale 1ns / 1ps

import axi_vip_pkg::*;
import fir_axi_vip_sim_axi_vip_0_0_pkg::*;

module tb_fir_axi_vip;

    bit clk = 0;
    bit resetn = 0;

    fir_axi_vip_sim_wrapper dut (
        .clk_in1_0(clk),
        .ext_reset_in_0(resetn)
    );

    // 100 MHz input clock
    always #5 clk = ~clk;

    // AXI VIP master agent
    fir_axi_vip_sim_axi_vip_0_0_mst_t master_agent;

    xil_axi_resp_t resp;
    bit [31:0] read_data;

    initial begin
        $display("======================================");
        $display(" FIR AXI VIP BASIC CONNECTIVITY TEST");
        $display("======================================");

        // Hold reset
        resetn = 0;
        repeat (20) @(posedge clk);
        resetn = 1;

        // Allow clock and reset infrastructure to stabilise
        repeat (30) @(posedge clk);

        master_agent = new(
            "FIR AXI VIP Master",
            dut.fir_axi_vip_sim_i.axi_vip_0.inst.IF
        );

        master_agent.start_master();

        // Read FIR IP ID register
        master_agent.AXI4LITE_READ_BURST(
            32'h4000000C,
            3'b000,
            read_data,
            resp
        );

        $display("ID response = %h", resp);
        $display("ID data     = %h", read_data);

        if (resp != XIL_AXI_RESP_OKAY) begin
            $display("FAIL: AXI read response error");
            $fatal;
        end

        if (read_data !== 32'hF1A00100) begin
            $display("FAIL: Incorrect FIR IP ID");
            $fatal;
        end

        $display("PASS: FIR IP ID read successfully");

        #100;
        $finish;
    end

    // Simulation watchdog
    initial begin
        #100000;
        $fatal(1, "FAIL: Simulation timeout");
    end

endmodule