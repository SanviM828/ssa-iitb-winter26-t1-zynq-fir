// SPDX-License-Identifier: Apache-2.0
// -----------------------------------------------------------------------------
// axi_lite_slave : AXI4-Lite slave (32-bit data, 12-bit address) and register
//                  bank of the T-1 FIR accelerator. Implements register_map.md.
//
// Address map (byte offsets):
//   0x000 CTRL (W)   0x004 STATUS (R)   0x008 N_SAMPLES (R/W)   0x00C ID (R)
//   0x010..0x04C COEF[0..15] (R/W)      0x050 CYCLES (R)
//   0x400..0x7FC IN_BUF (W)             0x800..0xBFC OUT_BUF (R)
//   everything else in the 4 KB window is reserved (reads 0, writes ignored)
//
// ---- WRITE CHANNEL (AW, W, B) ------------------------------------------------
//  * AW and W are accepted independently, in any order, with their own READY.
//  * One write outstanding: AWREADY/WREADY stay low while a captured address or
//    data word is waiting for its partner or while a response is pending.
//  * When both address and data are held (wr_exec) the write is performed in
//    ONE clock cycle (register / RAM write, START / SOFT_RESET pulse) and
//    BVALID is set by the same clock edge. START and SOFT_RESET therefore change
//    BUSY / DONE / ERROR / CYCLES at the same edge that BVALID rises: the
//    status is already updated when the master sees the write response.
//  * BVALID and BRESP stay stable until BREADY.
//
// ---- READ CHANNEL (AR, R) ----------------------------------------------------
//  * ARREADY is high only when no read is outstanding.
//  * Cycle 0 (AR handshake)  : ARADDR captured.
//  * Cycle 1 (rd_pend = 1)   : IN OUT_BUF case the RAM read address is applied;
//                              register values are sampled into rdata_reg_q.
//  * Cycle 2 (rvalid = 1)    : RDATA valid. OUT_BUF data comes from the RAM
//                              output register (1 clock BRAM latency), so RVALID
//                              is never raised before the data is there.
//  * RVALID/RDATA/RRESP stay stable until RREADY (the RAM output register only
//    changes when a new read is issued, and no new read can be issued while
//    RVALID = 1).
//
// ---- ASSUMPTIONS (not defined by the register map) ---------------------------
//  * AWPROT / ARPROT are ignored.
//  * Address bits [1:0] are ignored (an unaligned address is treated as the
//    word-aligned address).
//  * OUT_BUF reads are forced to 0 only while BUSY = 1; when BUSY = 0 the RAM
//    content is returned (register_map.md 3.8 leaves this open).
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module axi_lite_slave (
    input  wire         ACLK,
    input  wire         ARESETN,

    // AXI4-Lite write address channel
    input  wire [11:0]  S_AXI_AWADDR,
    input  wire [2:0]   S_AXI_AWPROT,
    input  wire         S_AXI_AWVALID,
    output wire         S_AXI_AWREADY,
    // write data channel
    input  wire [31:0]  S_AXI_WDATA,
    input  wire [3:0]   S_AXI_WSTRB,
    input  wire         S_AXI_WVALID,
    output wire         S_AXI_WREADY,
    // write response channel
    output wire [1:0]   S_AXI_BRESP,
    output wire         S_AXI_BVALID,
    input  wire         S_AXI_BREADY,
    // read address channel
    input  wire [11:0]  S_AXI_ARADDR,
    input  wire [2:0]   S_AXI_ARPROT,
    input  wire         S_AXI_ARVALID,
    output wire         S_AXI_ARREADY,
    // read data channel
    output wire [31:0]  S_AXI_RDATA,
    output wire [1:0]   S_AXI_RRESP,
    output wire         S_AXI_RVALID,
    input  wire         S_AXI_RREADY,

    // to / from the FIR engine
    output wire         start_req,
    output wire         soft_reset_req,
    output wire [8:0]   n_samples,
    output wire [255:0] coef_flat,
    output wire         ib_we,
    output wire [7:0]   ib_waddr,
    output wire [15:0]  ib_wdata,
    output wire         ob_re,
    output wire [7:0]   ob_raddr,
    input  wire [15:0]  ob_rdata,
    input  wire         busy,
    input  wire         done,
    input  wire         error,
    input  wire [31:0]  cycles
);

    localparam [31:0] ID_VALUE = 32'hF1A00100;

    // register word indices (addr[9:2]) inside region 00
    localparam [7:0] IDX_CTRL     = 8'd0;
    localparam [7:0] IDX_STATUS   = 8'd1;
    localparam [7:0] IDX_NSAMPLES = 8'd2;
    localparam [7:0] IDX_ID       = 8'd3;
    localparam [7:0] IDX_COEF0    = 8'd4;
    localparam [7:0] IDX_COEF15   = 8'd19;
    localparam [7:0] IDX_CYCLES   = 8'd20;

    // =========================================================================
    // Write channel
    // =========================================================================
    reg         aw_got;        // a write address is held
    reg         w_got;         // write data is held
    reg  [11:0] aw_addr_q;
    reg  [31:0] w_data_q;
    reg  [3:0]  w_strb_q;
    reg         bvalid;

    assign S_AXI_AWREADY = ~aw_got & ~bvalid;
    assign S_AXI_WREADY  = ~w_got  & ~bvalid;
    assign S_AXI_BRESP   = 2'b00;                 // OKAY, always
    assign S_AXI_BVALID  = bvalid;

    wire aw_fire  = S_AXI_AWVALID & S_AXI_AWREADY;
    wire w_fire   = S_AXI_WVALID  & S_AXI_WREADY;
    wire wr_exec  = aw_got & w_got;               // perform the write now

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            aw_got    <= 1'b0;
            w_got     <= 1'b0;
            aw_addr_q <= 12'd0;
            w_data_q  <= 32'd0;
            w_strb_q  <= 4'd0;
            bvalid    <= 1'b0;
        end else begin
            if (aw_fire) begin
                aw_got    <= 1'b1;
                aw_addr_q <= S_AXI_AWADDR;
            end
            if (w_fire) begin
                w_got    <= 1'b1;
                w_data_q <= S_AXI_WDATA;
                w_strb_q <= S_AXI_WSTRB;
            end
            if (wr_exec) begin
                aw_got <= 1'b0;
                w_got  <= 1'b0;
                bvalid <= 1'b1;
            end else if (bvalid & S_AXI_BREADY) begin
                bvalid <= 1'b0;
            end
        end
    end

    // ---- write decode (uses the held address / data / strobes) -------------
    wire [1:0] wr_region = aw_addr_q[11:10];
    wire [7:0] wr_idx    = aw_addr_q[9:2];

    // data bytes that the master marked valid; unstrobed lanes count as 0
    wire [31:0] wr_masked = { (w_strb_q[3] ? w_data_q[31:24] : 8'h00),
                              (w_strb_q[2] ? w_data_q[23:16] : 8'h00),
                              (w_strb_q[1] ? w_data_q[15:8]  : 8'h00),
                              (w_strb_q[0] ? w_data_q[7:0]   : 8'h00) };

    wire wr_lo16  = (w_strb_q[1:0] == 2'b11);     // both low byte lanes strobed
    wire wr_reg   = wr_exec & (wr_region == 2'b00);

    // CTRL: needs WSTRB[0]; SOFT_RESET wins over START
    wire wr_ctrl  = wr_reg & (wr_idx == IDX_CTRL) & w_strb_q[0];
    assign soft_reset_req = wr_ctrl & wr_masked[1];
    assign start_req      = wr_ctrl & wr_masked[0] & ~wr_masked[1];

    // N_SAMPLES: idle, both low lanes strobed, strobed value in 1..256
    wire n_val_ok = (wr_masked >= 32'd1) & (wr_masked <= 32'd256);
    wire wr_nsamp = wr_reg & (wr_idx == IDX_NSAMPLES) & wr_lo16 & ~busy & n_val_ok;

    // COEF[k]: idle, both low lanes strobed
    wire       coef_sel = (wr_idx >= IDX_COEF0) & (wr_idx <= IDX_COEF15);
    wire [7:0] coef_k8  = wr_idx - IDX_COEF0;
    wire [3:0] coef_k   = coef_k8[3:0];
    wire       wr_coef  = wr_reg & coef_sel & wr_lo16 & ~busy;

    // IN_BUF: idle, both low lanes strobed
    assign ib_we    = wr_exec & (wr_region == 2'b01) & wr_lo16 & ~busy;
    assign ib_waddr = wr_idx;
    assign ib_wdata = w_data_q[15:0];

    reg [8:0]   n_samples_r;
    reg [255:0] coef_r;

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            n_samples_r <= 9'd256;      // 0x100
            coef_r      <= 256'd0;
        end else begin
            if (wr_nsamp)
                n_samples_r <= wr_masked[8:0];
            if (wr_coef)
                coef_r[16*coef_k +: 16] <= w_data_q[15:0];
        end
    end

    assign n_samples = n_samples_r;
    assign coef_flat = coef_r;

    // =========================================================================
    // Read channel
    // =========================================================================
    reg         rd_pend;         // AR accepted, data being fetched this cycle
    reg         rvalid;
    reg  [11:0] ar_addr_q;
    reg  [31:0] rdata_reg_q;     // sampled register value
    reg         sel_ob_q;        // response is an OUT_BUF read
    reg         busy_q;          // BUSY seen when the OUT_BUF read was performed

    assign S_AXI_ARREADY = ~rd_pend & ~rvalid;
    assign S_AXI_RVALID  = rvalid;
    assign S_AXI_RRESP   = 2'b00;                 // OKAY, always

    wire ar_fire = S_AXI_ARVALID & S_AXI_ARREADY;

    // register read mux (combinational on the held address)
    wire [1:0] rd_region = ar_addr_q[11:10];
    wire [7:0] rd_idx    = ar_addr_q[9:2];
    wire [7:0] rd_k8     = rd_idx - IDX_COEF0;
    wire [3:0] rd_k      = rd_k8[3:0];
    wire [15:0] rd_coef  = coef_r[16*rd_k +: 16];

    reg [31:0] reg_rdata;
    always @* begin
        reg_rdata = 32'd0;
        if (rd_region == 2'b00) begin
            if (rd_idx == IDX_STATUS)
                reg_rdata = {29'd0, error, done, busy};
            else if (rd_idx == IDX_NSAMPLES)
                reg_rdata = {23'd0, n_samples_r};
            else if (rd_idx == IDX_ID)
                reg_rdata = ID_VALUE;
            else if (rd_idx == IDX_CYCLES)
                reg_rdata = cycles;
            else if ((rd_idx >= IDX_COEF0) && (rd_idx <= IDX_COEF15))
                reg_rdata = {{16{rd_coef[15]}}, rd_coef};   // sign-extended
        end
    end

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            rd_pend     <= 1'b0;
            rvalid      <= 1'b0;
            ar_addr_q   <= 12'd0;
            rdata_reg_q <= 32'd0;
            sel_ob_q    <= 1'b0;
            busy_q      <= 1'b0;
        end else begin
            if (ar_fire) begin
                rd_pend   <= 1'b1;
                ar_addr_q <= S_AXI_ARADDR;
            end
            if (rd_pend) begin
                rd_pend     <= 1'b0;
                rvalid      <= 1'b1;
                rdata_reg_q <= reg_rdata;
                sel_ob_q    <= (rd_region == 2'b10);
                busy_q      <= busy;
            end else if (rvalid & S_AXI_RREADY) begin
                rvalid <= 1'b0;
            end
        end
    end

    // OUT_BUF RAM read: address applied while rd_pend = 1, data one clock later
    assign ob_re    = rd_pend;
    assign ob_raddr = ar_addr_q[9:2];

    // OUT_BUF data is sign-extended and forced to 0 if BUSY was set at the read
    assign S_AXI_RDATA = sel_ob_q ? (busy_q ? 32'd0 : {{16{ob_rdata[15]}}, ob_rdata})
                                  : rdata_reg_q;

endmodule
