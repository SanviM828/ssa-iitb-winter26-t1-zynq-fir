// SPDX-License-Identifier: Apache-2.0
`timescale 1ns / 1ps

module fir_sdp_ram #(
    parameter DATA_W = 16,
    parameter ADDR_W = 8
)(
    input  wire                  clk,

    // Write port
    input  wire                  we,
    input  wire [ADDR_W-1:0]     waddr,
    input  wire [DATA_W-1:0]     wdata,

    // Synchronous read port
    input  wire                  re,
    input  wire [ADDR_W-1:0]     raddr,
    output reg  [DATA_W-1:0]     rdata
);

    localparam DEPTH = (1 << ADDR_W);

    reg [DATA_W-1:0] mem [0:DEPTH-1];

    always @(posedge clk) begin
        if (we)
            mem[waddr] <= wdata;

        if (re)
            rdata <= mem[raddr];
    end

endmodule