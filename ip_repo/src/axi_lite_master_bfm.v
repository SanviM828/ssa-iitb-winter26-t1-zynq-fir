// SPDX-License-Identifier: Apache-2.0
// -----------------------------------------------------------------------------
// axi_lite_master_bfm : AXI4-Lite master bus functional model (simulation only).
//
// Tasks (call them hierarchically, e.g.  bfm.wr(12'h008, 32'd256); ):
//   axi_write(addr,data,strb, aw_delay,w_delay,b_delay, resp)
//        AW and W are driven by two independent threads. aw_delay / w_delay are
//        the number of clock cycles each channel waits before raising VALID, so
//        AW-first, W-first or simultaneous writes are all possible.
//        b_delay >= 0 : BREADY is raised b_delay cycles AFTER BVALID is seen
//        b_delay <  0 : BREADY is held high before the write starts
//   axi_read(addr, ar_delay, r_delay, data, resp)      (r_delay as b_delay)
//   axi_write_pipe2 / axi_read_pipe2 : two back-to-back transactions issued
//        without waiting for the first response (checks one-at-a-time behaviour)
//   wr(addr,data) / rd(addr,data) : full-strobe, no-delay shortcuts that also
//        check the response code
//
// Timing convention: the BFM drives its outputs 1 ns after a rising clock edge
// and samples the DUT outputs AT the rising edge (before the DUT's non-blocking
// updates), i.e. it sees exactly what the DUT sees.
//
// Built-in protocol monitor (counts in proto_errors):
//   * BVALID / RVALID must not drop, and BRESP / RDATA / RRESP must not change,
//     until the master has accepted the response
//   * BRESP / RRESP must be OKAY (2'b00)
//   * no response may appear without a matching, completed request
//   * no X on BVALID / RVALID / READY outputs and on payload while VALID = 1
//   * handshakes that do not complete within TIMEOUT cycles (timeout_errors)
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module axi_lite_master_bfm #(
    parameter TIMEOUT = 2000
) (
    input  wire        ACLK,
    input  wire        ARESETN,

    output reg  [11:0] M_AXI_AWADDR,
    output reg  [2:0]  M_AXI_AWPROT,
    output reg         M_AXI_AWVALID,
    input  wire        M_AXI_AWREADY,

    output reg  [31:0] M_AXI_WDATA,
    output reg  [3:0]  M_AXI_WSTRB,
    output reg         M_AXI_WVALID,
    input  wire        M_AXI_WREADY,

    input  wire [1:0]  M_AXI_BRESP,
    input  wire        M_AXI_BVALID,
    output reg         M_AXI_BREADY,

    output reg  [11:0] M_AXI_ARADDR,
    output reg  [2:0]  M_AXI_ARPROT,
    output reg         M_AXI_ARVALID,
    input  wire        M_AXI_ARREADY,

    input  wire [31:0] M_AXI_RDATA,
    input  wire [1:0]  M_AXI_RRESP,
    input  wire        M_AXI_RVALID,
    output reg         M_AXI_RREADY
);

    integer proto_errors;
    integer timeout_errors;
    integer n_writes;
    integer n_reads;

    // handshake counters used by the monitor
    integer aw_hs, w_hs, b_hs, ar_hs, r_hs;

    initial begin
        proto_errors   = 0;
        timeout_errors = 0;
        n_writes       = 0;
        n_reads        = 0;
        aw_hs = 0; w_hs = 0; b_hs = 0; ar_hs = 0; r_hs = 0;
        M_AXI_AWADDR  = 12'd0;  M_AXI_AWPROT = 3'd0;  M_AXI_AWVALID = 1'b0;
        M_AXI_WDATA   = 32'd0;  M_AXI_WSTRB  = 4'd0;  M_AXI_WVALID  = 1'b0;
        M_AXI_BREADY  = 1'b0;
        M_AXI_ARADDR  = 12'd0;  M_AXI_ARPROT = 3'd0;  M_AXI_ARVALID = 1'b0;
        M_AXI_RREADY  = 1'b0;
    end

    // ------------------------------------------------------------------
    // Low-level helpers: wait for a handshake on one channel.
    // Each is called right after VALID (or READY) has been driven.
    // ------------------------------------------------------------------
    task wait_aw_hs;
        integer t;
        begin
            t = 0;
            @(posedge ACLK);
            while (!M_AXI_AWREADY && t < TIMEOUT) begin
                @(posedge ACLK);
                t = t + 1;
            end
            if (t >= TIMEOUT) begin
                timeout_errors = timeout_errors + 1;
                $display("[BFM] TIMEOUT waiting for AWREADY at %0t", $time);
            end
        end
    endtask

    task wait_w_hs;
        integer t;
        begin
            t = 0;
            @(posedge ACLK);
            while (!M_AXI_WREADY && t < TIMEOUT) begin
                @(posedge ACLK);
                t = t + 1;
            end
            if (t >= TIMEOUT) begin
                timeout_errors = timeout_errors + 1;
                $display("[BFM] TIMEOUT waiting for WREADY at %0t", $time);
            end
        end
    endtask

    task wait_ar_hs;
        integer t;
        begin
            t = 0;
            @(posedge ACLK);
            while (!M_AXI_ARREADY && t < TIMEOUT) begin
                @(posedge ACLK);
                t = t + 1;
            end
            if (t >= TIMEOUT) begin
                timeout_errors = timeout_errors + 1;
                $display("[BFM] TIMEOUT waiting for ARREADY at %0t", $time);
            end
        end
    endtask

    // wait until BVALID is seen at a clock edge (sampled before the edge)
    task wait_bvalid;
        integer t;
        begin
            t = 0;
            @(posedge ACLK);
            while (!M_AXI_BVALID && t < TIMEOUT) begin
                @(posedge ACLK);
                t = t + 1;
            end
            if (t >= TIMEOUT) begin
                timeout_errors = timeout_errors + 1;
                $display("[BFM] TIMEOUT waiting for BVALID at %0t", $time);
            end
        end
    endtask

    task wait_rvalid;
        integer t;
        begin
            t = 0;
            @(posedge ACLK);
            while (!M_AXI_RVALID && t < TIMEOUT) begin
                @(posedge ACLK);
                t = t + 1;
            end
            if (t >= TIMEOUT) begin
                timeout_errors = timeout_errors + 1;
                $display("[BFM] TIMEOUT waiting for RVALID at %0t", $time);
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Single write with independent AW / W threads
    // ------------------------------------------------------------------
    task axi_write;
        input [11:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        input integer aw_delay;
        input integer w_delay;
        input integer b_delay;
        output [1:0] resp;
        begin
            if (b_delay < 0) begin
                #1 M_AXI_BREADY = 1'b1;
            end
            fork
                begin : aw_thread
                    repeat (aw_delay) @(posedge ACLK);
                    #1;
                    M_AXI_AWADDR  = addr;
                    M_AXI_AWPROT  = 3'b000;
                    M_AXI_AWVALID = 1'b1;
                    wait_aw_hs;
                    #1 M_AXI_AWVALID = 1'b0;
                end
                begin : w_thread
                    repeat (w_delay) @(posedge ACLK);
                    #1;
                    M_AXI_WDATA  = data;
                    M_AXI_WSTRB  = strb;
                    M_AXI_WVALID = 1'b1;
                    wait_w_hs;
                    #1 M_AXI_WVALID = 1'b0;
                end
                begin : b_thread
                    wait_bvalid;                       // BVALID seen at edge E
                    if (b_delay < 0) begin
                        // BREADY already high: handshake took place at edge E
                        resp = M_AXI_BRESP;
                        #1 M_AXI_BREADY = 1'b0;
                    end else begin
                        repeat (b_delay) @(posedge ACLK);
                        #1 M_AXI_BREADY = 1'b1;
                        @(posedge ACLK);               // handshake edge
                        resp = M_AXI_BRESP;
                        #1 M_AXI_BREADY = 1'b0;
                    end
                end
            join
            n_writes = n_writes + 1;
        end
    endtask

    // ------------------------------------------------------------------
    // Single read
    // ------------------------------------------------------------------
    task axi_read;
        input [11:0] addr;
        input integer ar_delay;
        input integer r_delay;
        output [31:0] data;
        output [1:0]  resp;
        begin
            repeat (ar_delay) @(posedge ACLK);
            #1;
            if (r_delay < 0) M_AXI_RREADY = 1'b1;
            M_AXI_ARADDR  = addr;
            M_AXI_ARPROT  = 3'b000;
            M_AXI_ARVALID = 1'b1;
            wait_ar_hs;
            #1 M_AXI_ARVALID = 1'b0;
            wait_rvalid;                               // RVALID seen at edge E
            if (r_delay < 0) begin
                data = M_AXI_RDATA;                    // handshake at edge E
                resp = M_AXI_RRESP;
                #1 M_AXI_RREADY = 1'b0;
            end else begin
                repeat (r_delay) @(posedge ACLK);
                #1 M_AXI_RREADY = 1'b1;
                @(posedge ACLK);                       // handshake edge
                data = M_AXI_RDATA;
                resp = M_AXI_RRESP;
                #1 M_AXI_RREADY = 1'b0;
            end
            n_reads = n_reads + 1;
        end
    endtask

    // ------------------------------------------------------------------
    // Two writes issued back to back, responses accepted late
    // ------------------------------------------------------------------
    task axi_write_pipe2;
        input [11:0] a1;
        input [31:0] d1;
        input [11:0] a2;
        input [31:0] d2;
        input integer b_delay;
        begin
            fork
                begin : aw_pipe
                    #1; M_AXI_AWADDR = a1; M_AXI_AWVALID = 1'b1;
                    wait_aw_hs;
                    #1; M_AXI_AWADDR = a2;                 // second address, VALID stays high
                    wait_aw_hs;
                    #1; M_AXI_AWVALID = 1'b0;
                end
                begin : w_pipe
                    #1; M_AXI_WDATA = d1; M_AXI_WSTRB = 4'hF; M_AXI_WVALID = 1'b1;
                    wait_w_hs;
                    #1; M_AXI_WDATA = d2;
                    wait_w_hs;
                    #1; M_AXI_WVALID = 1'b0;
                end
                begin : b_pipe
                    wait_bvalid;
                    repeat (b_delay) @(posedge ACLK);
                    #1 M_AXI_BREADY = 1'b1;
                    @(posedge ACLK);
                    #1 M_AXI_BREADY = 1'b0;
                    wait_bvalid;
                    repeat (b_delay) @(posedge ACLK);
                    #1 M_AXI_BREADY = 1'b1;
                    @(posedge ACLK);
                    #1 M_AXI_BREADY = 1'b0;
                end
            join
            n_writes = n_writes + 2;
        end
    endtask

    // ------------------------------------------------------------------
    // Two reads issued back to back, data accepted late
    // ------------------------------------------------------------------
    task axi_read_pipe2;
        input [11:0] a1;
        input [11:0] a2;
        input integer r_delay;
        output [31:0] d1;
        output [31:0] d2;
        begin
            fork
                begin : ar_pipe
                    #1; M_AXI_ARADDR = a1; M_AXI_ARVALID = 1'b1;
                    wait_ar_hs;
                    #1; M_AXI_ARADDR = a2;
                    wait_ar_hs;
                    #1; M_AXI_ARVALID = 1'b0;
                end
                begin : r_pipe
                    wait_rvalid;
                    repeat (r_delay) @(posedge ACLK);
                    #1 M_AXI_RREADY = 1'b1;
                    @(posedge ACLK);
                    d1 = M_AXI_RDATA;
                    #1 M_AXI_RREADY = 1'b0;
                    wait_rvalid;
                    repeat (r_delay) @(posedge ACLK);
                    #1 M_AXI_RREADY = 1'b1;
                    @(posedge ACLK);
                    d2 = M_AXI_RDATA;
                    #1 M_AXI_RREADY = 1'b0;
                end
            join
            n_reads = n_reads + 2;
        end
    endtask

    // ------------------------------------------------------------------
    // Shortcuts: full strobes, no delays, BREADY / RREADY held high
    // ------------------------------------------------------------------
    reg [1:0]  sc_resp;
    reg [31:0] sc_data;

    task wr;
        input [11:0] addr;
        input [31:0] data;
        begin
            axi_write(addr, data, 4'hF, 0, 0, -1, sc_resp);
            if (sc_resp !== 2'b00) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: write to 0x%03h returned BRESP=%b", addr, sc_resp);
            end
        end
    endtask

    task rd;
        input  [11:0] addr;
        output [31:0] data;
        begin
            axi_read(addr, 0, -1, sc_data, sc_resp);
            data = sc_data;
            if (sc_resp !== 2'b00) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: read of 0x%03h returned RRESP=%b", addr, sc_resp);
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Protocol monitor
    // ------------------------------------------------------------------
    reg        prev_bvalid, prev_bready, prev_rvalid, prev_rready;
    reg [1:0]  prev_bresp,  prev_rresp;
    reg [31:0] prev_rdata;
    reg        mon_init;

    initial begin
        prev_bvalid = 1'b0; prev_bready = 1'b0;
        prev_rvalid = 1'b0; prev_rready = 1'b0;
        prev_bresp  = 2'b00; prev_rresp = 2'b00; prev_rdata = 32'd0;
        mon_init    = 1'b0;
    end

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            prev_bvalid <= 1'b0; prev_bready <= 1'b0;
            prev_rvalid <= 1'b0; prev_rready <= 1'b0;
            aw_hs = 0; w_hs = 0; b_hs = 0; ar_hs = 0; r_hs = 0;
        end else begin
            // --- X checks on control outputs
            if (^{M_AXI_AWREADY, M_AXI_WREADY, M_AXI_ARREADY, M_AXI_BVALID, M_AXI_RVALID} === 1'bx) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: X on a READY/VALID output at %0t", $time);
            end
            // --- payload checks while VALID
            if (M_AXI_BVALID && (^M_AXI_BRESP === 1'bx || M_AXI_BRESP !== 2'b00)) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: BRESP=%b (expected OKAY) at %0t", M_AXI_BRESP, $time);
            end
            if (M_AXI_RVALID && (^{M_AXI_RDATA, M_AXI_RRESP} === 1'bx || M_AXI_RRESP !== 2'b00)) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: RDATA=%h RRESP=%b (X or not OKAY) at %0t", M_AXI_RDATA, M_AXI_RRESP, $time);
            end
            // --- stability: a pending response must not change or vanish
            if (prev_bvalid && !prev_bready) begin
                if (!M_AXI_BVALID || M_AXI_BRESP !== prev_bresp) begin
                    proto_errors = proto_errors + 1;
                    $display("[BFM] ERROR: BVALID/BRESP not held until BREADY at %0t", $time);
                end
            end
            if (prev_rvalid && !prev_rready) begin
                if (!M_AXI_RVALID || M_AXI_RDATA !== prev_rdata || M_AXI_RRESP !== prev_rresp) begin
                    proto_errors = proto_errors + 1;
                    $display("[BFM] ERROR: RVALID/RDATA not held until RREADY at %0t (was %h, now %h)",
                             $time, prev_rdata, M_AXI_RDATA);
                end
            end
            // --- no response without a completed request
            if (M_AXI_BVALID && !(aw_hs > b_hs && w_hs > b_hs)) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: BVALID before both AW and W were accepted at %0t", $time);
            end
            if (M_AXI_RVALID && !(ar_hs > r_hs)) begin
                proto_errors = proto_errors + 1;
                $display("[BFM] ERROR: RVALID without an accepted AR at %0t", $time);
            end
            // --- count handshakes (values before this edge)
            if (M_AXI_AWVALID && M_AXI_AWREADY) aw_hs = aw_hs + 1;
            if (M_AXI_WVALID  && M_AXI_WREADY)  w_hs  = w_hs  + 1;
            if (M_AXI_ARVALID && M_AXI_ARREADY) ar_hs = ar_hs + 1;
            if (M_AXI_BVALID  && M_AXI_BREADY)  b_hs  = b_hs  + 1;
            if (M_AXI_RVALID  && M_AXI_RREADY)  r_hs  = r_hs  + 1;
            // --- remember
            prev_bvalid <= M_AXI_BVALID; prev_bready <= M_AXI_BREADY; prev_bresp <= M_AXI_BRESP;
            prev_rvalid <= M_AXI_RVALID; prev_rready <= M_AXI_RREADY;
            prev_rdata  <= M_AXI_RDATA;  prev_rresp  <= M_AXI_RRESP;
        end
    end

endmodule
