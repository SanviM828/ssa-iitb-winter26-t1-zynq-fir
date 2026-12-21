// SPDX-License-Identifier: Apache-2.0
// -----------------------------------------------------------------------------
// fir_engine : FIR compute engine = control FSM + datapath + the two buffers.
//
//            +--------------------------- fir_engine ---------------------------+
//  IN_BUF    |  fir_sdp_ram    fir_control (FSM, flags, CYCLES)                   |
//  write --> |  u_ibuf  -----> fir_datapath ----> fir_sdp_ram u_obuf  --> OUT_BUF|
//  (AXI)     |   ^ read addr        u_dp               ^ write addr    read (AXI) |
//            |   +--------- fir_control u_ctrl --------+                          |
//            +-----------------------------------------------------------------+
//
// IN_BUF  : written by the AXI slave, read by the control FSM (1 sample/clock).
// OUT_BUF : written by the datapath result stream, read by the AXI slave.
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module fir_engine (
    input  wire         clk,
    input  wire         rst_n,

    // control / configuration from the AXI register bank
    input  wire         start_req,
    input  wire         soft_reset_req,
    input  wire [8:0]   n_samples,
    input  wire [255:0] coef_flat,

    // IN_BUF write port (AXI side)
    input  wire         ib_we,
    input  wire [7:0]   ib_waddr,
    input  wire [15:0]  ib_wdata,

    // OUT_BUF read port (AXI side, 1 clock latency)
    input  wire         ob_re,
    input  wire [7:0]   ob_raddr,
    output wire [15:0]  ob_rdata,

    // status to the AXI register bank
    output wire         busy,
    output wire         done,
    output wire         error,
    output wire [31:0]  cycles
);

    // control <-> buffers / datapath
    wire        ibuf_re;
    wire [7:0]  ibuf_raddr;
    wire [15:0] ibuf_rdata;
    wire        samp_valid;
    wire        dp_clear;
    wire        obuf_we;
    wire [7:0]  obuf_waddr;
    wire        y_valid;
    wire signed [15:0] y_data;

    fir_control u_ctrl (
        .clk            (clk),
        .rst_n          (rst_n),
        .start_req      (start_req),
        .soft_reset_req (soft_reset_req),
        .n_samples      (n_samples),
        .y_valid        (y_valid),
        .busy           (busy),
        .done           (done),
        .error          (error),
        .cycles         (cycles),
        .ibuf_re        (ibuf_re),
        .ibuf_raddr     (ibuf_raddr),
        .samp_valid     (samp_valid),
        .dp_clear       (dp_clear),
        .obuf_we        (obuf_we),
        .obuf_waddr     (obuf_waddr)
    );

    fir_sdp_ram #(.DATA_W(16), .ADDR_W(8)) u_ibuf (
        .clk   (clk),
        .we    (ib_we),
        .waddr (ib_waddr),
        .wdata (ib_wdata),
        .re    (ibuf_re),
        .raddr (ibuf_raddr),
        .rdata (ibuf_rdata)
    );

    fir_datapath u_dp (
        .clk       (clk),
        .rst_n     (rst_n),
        .clear     (dp_clear),
        .in_valid  (samp_valid),
        .in_sample (ibuf_rdata),
        .coef_flat (coef_flat),
        .out_valid (y_valid),
        .out_sample(y_data)
    );

    fir_sdp_ram #(.DATA_W(16), .ADDR_W(8)) u_obuf (
        .clk   (clk),
        .we    (obuf_we),
        .waddr (obuf_waddr),
        .wdata (y_data),
        .re    (ob_re),
        .raddr (ob_raddr),
        .rdata (ob_rdata)
    );

endmodule
