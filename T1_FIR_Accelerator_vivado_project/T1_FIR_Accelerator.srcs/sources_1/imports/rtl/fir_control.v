// SPDX-License-Identifier: Apache-2.0
// -----------------------------------------------------------------------------
// fir_control : control FSM, status flags and CYCLES counter.
//
//   IDLE --accepted START--> RUN --N reads issued--> DRAIN --last result
//   written--> IDLE.   SOFT_RESET returns to IDLE from any state.
//   DONE is a sticky status flag, not a state.
//
// Timing convention used in the comments below (see docs/rtl_implementation_notes.md):
//   E0  = clock edge at which an accepted START changes the state
//   E1.. = following clock edges; "period j" is the clock period that ends at Ej.
//
//   period 1..N   : state = RUN, IN_BUF read address = 0 .. N-1
//   period N+1..  : state = DRAIN, no more reads
//   edge E(N+8)   : last y[n] is written to OUT_BUF, DONE is set, BUSY clears
//                   and CYCLES takes its final value N + 8
//
// The end of the block is detected from the datapath itself (a counter of
// result samples written), not from an assumed pipeline depth.
//
// START rules (register_map.md 3.1, 4.5):
//   * START with busy = 0 (value BEFORE the edge) is accepted.
//   * START with busy = 1 is ignored and sets ERROR. This also covers a START
//     processed on the very edge where the block completes, because busy is
//     still 1 before that edge.
//   * SOFT_RESET wins over START.
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module fir_control (
    input  wire        clk,
    input  wire        rst_n,

    // from the register bank
    input  wire        start_req,        // one-cycle pulse, CTRL.START written
    input  wire        soft_reset_req,   // one-cycle pulse, CTRL.SOFT_RESET written
    input  wire [8:0]  n_samples,        // block length N, 1..256

    // from the datapath
    input  wire        y_valid,          // y_data is a new result (registered)

    // status, to the register bank
    output reg         busy,
    output reg         done,
    output reg         error,
    output reg  [31:0] cycles,

    // IN_BUF read port (synchronous RAM, 1 clock latency)
    output wire        ibuf_re,
    output wire [7:0]  ibuf_raddr,
    output reg         samp_valid,       // IN_BUF data of the previous cycle is valid

    // datapath control
    output wire        dp_clear,         // zero history, flush valid tags

    // OUT_BUF write port
    output wire        obuf_we,
    output wire [7:0]  obuf_waddr
);

    localparam [1:0] S_IDLE  = 2'd0;
    localparam [1:0] S_RUN   = 2'd1;
    localparam [1:0] S_DRAIN = 2'd2;

    reg [1:0] state;
    reg [8:0] rd_idx;     // next IN_BUF index to read, 0 .. N
    reg [8:0] out_idx;    // index of the next result to be written, 0 .. N

    wire [8:0] n_last = n_samples - 9'd1;

    // an accepted START: not busy before the edge, SOFT_RESET has priority
    wire start_accept = start_req & ~soft_reset_req & ~busy;

    // last result of the block is being written to OUT_BUF at this edge
    wire finish = y_valid & busy & (out_idx == n_last);

    wire last_rd = (rd_idx == n_last);

    assign dp_clear   = soft_reset_req | start_accept;

    assign ibuf_re    = (state == S_RUN);
    assign ibuf_raddr = rd_idx[7:0];

    assign obuf_we    = y_valid & busy;
    assign obuf_waddr = out_idx[7:0];

    always @(posedge clk) begin
        if (!rst_n || soft_reset_req) begin
            state      <= S_IDLE;
            busy       <= 1'b0;
            done       <= 1'b0;
            error      <= 1'b0;
            cycles     <= 32'd0;
            rd_idx     <= 9'd0;
            out_idx    <= 9'd0;
            samp_valid <= 1'b0;
        end else begin
            // IN_BUF data is valid one clock after the read address
            samp_valid <= ibuf_re;

            // CYCLES counts clock periods with BUSY = 1 (including the last one)
            if (busy)
                cycles <= cycles + 32'd1;

            // every valid result is written to OUT_BUF, advance the write index
            if (y_valid & busy)
                out_idx <= out_idx + 9'd1;

            case (state)
                S_IDLE: begin
                    if (start_accept) begin
                        state   <= S_RUN;
                        busy    <= 1'b1;
                        done    <= 1'b0;
                        error   <= 1'b0;
                        cycles  <= 32'd0;
                        rd_idx  <= 9'd0;
                        out_idx <= 9'd0;
                    end
                end
                S_RUN: begin
                    rd_idx <= rd_idx + 9'd1;
                    if (last_rd)
                        state <= S_DRAIN;
                end
                S_DRAIN: begin
                    // wait for the pipeline; the end is detected by "finish"
                end
                default: state <= S_IDLE;
            endcase

            // block complete: BUSY clears, DONE sets, CYCLES takes its final
            // value (the increment above) on this same edge
            if (finish) begin
                state <= S_IDLE;
                busy  <= 1'b0;
                done  <= 1'b1;
            end

            // START while BUSY (including the completion edge): ERROR only,
            // the running block is not disturbed
            if (start_req & busy)
                error <= 1'b1;
        end
    end

endmodule
