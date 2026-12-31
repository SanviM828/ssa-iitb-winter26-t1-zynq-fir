// SPDX-License-Identifier: Apache-2.0
`timescale 1ns / 1ps
import axi_vip_pkg::*;
import axi_vip_0_pkg::*;

module tb_driver_vip;
    logic ACLK = 0, ARESETN = 0;
    always #5 ACLK = ~ACLK;

    wire [11:0] awaddr, araddr;
    wire [2:0]  awprot, arprot;
    wire [31:0] wdata, rdata;
    wire [3:0]  wstrb;
    wire [1:0]  bresp, rresp;
    wire awvalid, awready, wvalid, wready, bvalid, bready;
    wire arvalid, arready, rvalid, rready;

    axi_vip_0 vip (
        .aclk(ACLK), .aresetn(ARESETN),
        .m_axi_awaddr(awaddr), .m_axi_awprot(awprot), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wvalid(wvalid), .m_axi_wready(wready),
        .m_axi_bresp(bresp), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_araddr(araddr), .m_axi_arprot(arprot), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rvalid(rvalid), .m_axi_rready(rready));

    fir_accelerator_top dut (
        .ACLK(ACLK), .ARESETN(ARESETN),
        .S_AXI_AWADDR(awaddr), .S_AXI_AWPROT(awprot), .S_AXI_AWVALID(awvalid), .S_AXI_AWREADY(awready),
        .S_AXI_WDATA(wdata), .S_AXI_WSTRB(wstrb), .S_AXI_WVALID(wvalid), .S_AXI_WREADY(wready),
        .S_AXI_BRESP(bresp), .S_AXI_BVALID(bvalid), .S_AXI_BREADY(bready),
        .S_AXI_ARADDR(araddr), .S_AXI_ARPROT(arprot), .S_AXI_ARVALID(arvalid), .S_AXI_ARREADY(arready),
        .S_AXI_RDATA(rdata), .S_AXI_RRESP(rresp), .S_AXI_RVALID(rvalid), .S_AXI_RREADY(rready));

    axi_vip_0_mst_t agent;
    int n_wr = 0, n_rd = 0, n_err = 0;

    export "DPI-C" task sv_write32;
    export "DPI-C" task sv_read32;
    import "DPI-C" context task run_driver_test();

    task sv_write32(input int addr, input int data);
        xil_axi_resp_t resp;
        agent.AXI4LITE_WRITE_BURST(addr, 0, data, resp);
        n_wr++;
        if (resp != XIL_AXI_RESP_OKAY) n_err++;
    endtask

    task sv_read32(input int addr, output int data);
        xil_axi_resp_t resp;
        bit [31:0] d;
        agent.AXI4LITE_READ_BURST(addr, 0, d, resp);
        data = d;
        n_rd++;
        if (resp != XIL_AXI_RESP_OKAY) n_err++;
    endtask

    initial begin
        agent = new("master", vip.inst.IF);
        agent.start_master();
        repeat (20) @(posedge ACLK);
        ARESETN <= 1;
        repeat (10) @(posedge ACLK);
        run_driver_test();
        $display("AXI writes %0d, reads %0d, bad responses %0d", n_wr, n_rd, n_err);
        $finish;
    end
endmodule
