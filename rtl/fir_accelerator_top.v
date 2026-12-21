// SPDX-License-Identifier: Apache-2.0
// -----------------------------------------------------------------------------
// fir_accelerator_top : T-1 FIR accelerator, AXI4-Lite slave IP.
//
//   AXI4-Lite (32-bit data, 12-bit address, 4 KB window)
//        |
//   axi_lite_slave  (handshakes, register bank, address decode)
//        |   start/soft_reset pulses, N, coefficients, buffer ports, status
//   fir_engine      (fir_control + fir_datapath + IN_BUF + OUT_BUF)
//
// Clock ACLK (100 MHz target), reset ARESETN (active low, synchronous use).
// Register map: docs/register_map.md   Architecture: docs/fir_engine.md
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module fir_accelerator_top (
    input  wire         ACLK,
    input  wire         ARESETN,

    // AXI4-Lite slave
    input  wire [11:0]  S_AXI_AWADDR,
    input  wire [2:0]   S_AXI_AWPROT,
    input  wire         S_AXI_AWVALID,
    output wire         S_AXI_AWREADY,
    input  wire [31:0]  S_AXI_WDATA,
    input  wire [3:0]   S_AXI_WSTRB,
    input  wire         S_AXI_WVALID,
    output wire         S_AXI_WREADY,
    output wire [1:0]   S_AXI_BRESP,
    output wire         S_AXI_BVALID,
    input  wire         S_AXI_BREADY,
    input  wire [11:0]  S_AXI_ARADDR,
    input  wire [2:0]   S_AXI_ARPROT,
    input  wire         S_AXI_ARVALID,
    output wire         S_AXI_ARREADY,
    output wire [31:0]  S_AXI_RDATA,
    output wire [1:0]   S_AXI_RRESP,
    output wire         S_AXI_RVALID,
    input  wire         S_AXI_RREADY
);

    wire         start_req;
    wire         soft_reset_req;
    wire [8:0]   n_samples;
    wire [255:0] coef_flat;
    wire         ib_we;
    wire [7:0]   ib_waddr;
    wire [15:0]  ib_wdata;
    wire         ob_re;
    wire [7:0]   ob_raddr;
    wire [15:0]  ob_rdata;
    wire         busy, done, error;
    wire [31:0]  cycles;

    axi_lite_slave u_slave (
        .ACLK           (ACLK),
        .ARESETN        (ARESETN),
        .S_AXI_AWADDR   (S_AXI_AWADDR),
        .S_AXI_AWPROT   (S_AXI_AWPROT),
        .S_AXI_AWVALID  (S_AXI_AWVALID),
        .S_AXI_AWREADY  (S_AXI_AWREADY),
        .S_AXI_WDATA    (S_AXI_WDATA),
        .S_AXI_WSTRB    (S_AXI_WSTRB),
        .S_AXI_WVALID   (S_AXI_WVALID),
        .S_AXI_WREADY   (S_AXI_WREADY),
        .S_AXI_BRESP    (S_AXI_BRESP),
        .S_AXI_BVALID   (S_AXI_BVALID),
        .S_AXI_BREADY   (S_AXI_BREADY),
        .S_AXI_ARADDR   (S_AXI_ARADDR),
        .S_AXI_ARPROT   (S_AXI_ARPROT),
        .S_AXI_ARVALID  (S_AXI_ARVALID),
        .S_AXI_ARREADY  (S_AXI_ARREADY),
        .S_AXI_RDATA    (S_AXI_RDATA),
        .S_AXI_RRESP    (S_AXI_RRESP),
        .S_AXI_RVALID   (S_AXI_RVALID),
        .S_AXI_RREADY   (S_AXI_RREADY),
        .start_req      (start_req),
        .soft_reset_req (soft_reset_req),
        .n_samples      (n_samples),
        .coef_flat      (coef_flat),
        .ib_we          (ib_we),
        .ib_waddr       (ib_waddr),
        .ib_wdata       (ib_wdata),
        .ob_re          (ob_re),
        .ob_raddr       (ob_raddr),
        .ob_rdata       (ob_rdata),
        .busy           (busy),
        .done           (done),
        .error          (error),
        .cycles         (cycles)
    );

    fir_engine u_engine (
        .clk            (ACLK),
        .rst_n          (ARESETN),
        .start_req      (start_req),
        .soft_reset_req (soft_reset_req),
        .n_samples      (n_samples),
        .coef_flat      (coef_flat),
        .ib_we          (ib_we),
        .ib_waddr       (ib_waddr),
        .ib_wdata       (ib_wdata),
        .ob_re          (ob_re),
        .ob_raddr       (ob_raddr),
        .ob_rdata       (ob_rdata),
        .busy           (busy),
        .done           (done),
        .error          (error),
        .cycles         (cycles)
    );

endmodule
