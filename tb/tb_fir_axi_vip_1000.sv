`timescale 1ns / 1ps

// -----------------------------------------------------------------------------
// T-1 FIR Accelerator: 1,000-block AXI VIP regression.
//
// This testbench mirrors fir_ref.c / fir_ref.h and the register sequence in
// fir_driver.h. It drives the packaged FIR IP through the existing AXI VIP BD.
// No generated Vivado IP source is modified.
// -----------------------------------------------------------------------------

import axi_vip_pkg::*;
import fir_axi_vip_sim_axi_vip_0_0_pkg::*;

module tb_fir_axi_vip_1000;

    localparam logic [31:0] FIR_BASE       = 32'h4000_0000;
    localparam logic [31:0] FIR_ID_VALUE   = 32'hF1A0_0100;
    localparam logic [31:0] FIR_STATUS     = 32'h0000_0004;
    localparam logic [31:0] FIR_N_SAMPLES  = 32'h0000_0008;
    localparam logic [31:0] FIR_ID         = 32'h0000_000C;
    localparam logic [31:0] FIR_COEF_BASE  = 32'h0000_0010;
    localparam logic [31:0] FIR_CTRL       = 32'h0000_0000;
    localparam logic [31:0] FIR_IN_BASE    = 32'h0000_0400;
    localparam logic [31:0] FIR_OUT_BASE   = 32'h0000_0800;
    localparam logic [31:0] CTRL_START     = 32'h0000_0001;
    localparam logic [31:0] CTRL_SOFT_RST  = 32'h0000_0002;
    localparam logic [31:0] STATUS_BUSY    = 32'h0000_0001;
    localparam logic [31:0] STATUS_DONE    = 32'h0000_0002;
    localparam logic [31:0] STATUS_ERROR   = 32'h0000_0004;
    localparam logic [31:0] RNG_SEED       = 32'h5EED_1000;
    localparam logic [31:0] EXPECTED_FNV   = 32'h72CC_E4AE;

    bit clk = 1'b0;
    bit resetn = 1'b0;

    fir_axi_vip_sim_wrapper dut (
        .clk_in1_0(clk),
        .ext_reset_in_0(resetn)
    );

    always #5 clk = ~clk;

    fir_axi_vip_sim_axi_vip_0_0_mst_t master_agent;
    xil_axi_resp_t resp;
    bit [31:0] read_data;

    logic [31:0] rng_state;
    logic signed [15:0] coef [0:15];
    logic signed [15:0] sample_in [0:255];
    logic signed [15:0] expected [0:255];

    logic [31:0] rolling_hash;
    integer blocks_done;
    integer samples_checked;
    integer mismatches;

    // AXI VIP write: all driver accesses are full-word writes (WSTRB=1111).
    task automatic axi_write(input logic [31:0] offset,
                             input logic [31:0] data);
        begin
            master_agent.AXI4LITE_WRITE_BURST(
                FIR_BASE + offset, 3'b000, data, resp
            );
            if (resp != XIL_AXI_RESP_OKAY) begin
                $display("FAIL: AXI write offset=0x%03h data=0x%08h resp=%0d",
                         offset, data, resp);
                $fatal(1, "AXI write response was not OKAY");
            end
        end
    endtask

    // AXI VIP read: all accesses must return an OKAY response.
    task automatic axi_read(input logic [31:0] offset,
                            output logic [31:0] data);
        begin
            master_agent.AXI4LITE_READ_BURST(
                FIR_BASE + offset, 3'b000, data, resp
            );
            if (resp != XIL_AXI_RESP_OKAY) begin
                $display("FAIL: AXI read offset=0x%03h resp=%0d", offset, resp);
                $fatal(1, "AXI read response was not OKAY");
            end
        end
    endtask

    // Exact xorshift32 sequence from fir_ref.c. logic[31:0] enforces wraparound.
    task automatic rng_next(output logic [31:0] value);
        begin
            rng_state = rng_state ^ (rng_state << 13);
            rng_state = rng_state ^ (rng_state >> 17);
            rng_state = rng_state ^ (rng_state << 5);
            value = rng_state;
        end
    endtask

    task automatic rng_s16(output logic signed [15:0] value);
        logic [31:0] r;
        begin
            rng_next(r);
            value = $signed(r[31:16]);
        end
    endtask

    // Exact fir_rng_small(r, 1024): ((next >> 8) % 2049) - 1024.
    task automatic rng_small_1024(output logic signed [15:0] value);
        logic [31:0] r;
        integer unsigned residue;
        integer signed temp;
        begin
            rng_next(r);
            residue = (r >> 8) % 32'd2049;
            temp = $signed(residue) - 1024;
            value = temp[15:0];
        end
    endtask

    // Generates exactly the coefficient-then-input sequence used by
    // fir_ref_random_block(). RNG state is continuous across all 1,000 blocks.
    task automatic generate_block(input integer block_index);
        integer k;
        integer n;
        begin
            for (k = 0; k < 16; k = k + 1) begin
                if ((block_index % 2) == 0)
                    rng_s16(coef[k]);
                else
                    rng_small_1024(coef[k]);
            end
            for (n = 0; n < 256; n = n + 1)
                rng_s16(sample_in[n]);
        end
    endtask

    // Bit-exact software reference: int64 accumulation, add 0x4000,
    // arithmetic shift by 15, then signed 16-bit saturation.
    task automatic calculate_golden;
        integer i;
        integer k;
        logic signed [63:0] acc;
        logic signed [63:0] scaled;
        logic signed [63:0] product;
        begin
            for (i = 0; i < 256; i = i + 1) begin
                acc = 64'sd0;
                for (k = 0; k < 16; k = k + 1) begin
                    if (k <= i) begin
                        product = $signed(coef[k]) *
                                  $signed(sample_in[i-k]);
                        acc = acc + product;
                    end
                end
                scaled = (acc + 64'sh0000_0000_0000_4000) >>> 15;
                if (scaled > 64'sd32767)
                    expected[i] = 16'sh7FFF;
                else if (scaled < -64'sd32768)
                    expected[i] = 16'sh8000;
                else
                    expected[i] = scaled[15:0];
            end
        end
    endtask

    // C fir_ref_fnv1a(): hash each signed output's low byte, then high byte.
    task automatic update_hash(input logic signed [15:0] value);
        logic [15:0] uvalue;
        begin
            uvalue = value;
            rolling_hash = (rolling_hash ^ {24'd0, uvalue[7:0]}) *
                           32'h0100_0193;
            rolling_hash = (rolling_hash ^ {24'd0, uvalue[15:8]}) *
                           32'h0100_0193;
        end
    endtask

    task automatic wait_for_done(input integer block_index);
        integer poll_count;
        logic [31:0] status_word;
        bit completed;
        begin
            completed = 1'b0;
            status_word = 32'd0;
            for (poll_count = 0; poll_count < 100000; poll_count = poll_count + 1) begin
                axi_read(FIR_STATUS, status_word);
                if (status_word[2]) begin
                    $display("FAIL: ERROR status set on block %0d (STATUS=0x%08h)",
                             block_index, status_word);
                    $fatal(1, "FIR accelerator reported ERROR");
                end
                if (status_word[1]) begin
                    completed = 1'b1;
                    if (status_word[0]) begin
                        $display("FAIL: DONE and BUSY both asserted on block %0d", block_index);
                        $fatal(1, "Invalid final status");
                    end
                    break;
                end
            end
            if (!completed) begin
                $display("FAIL: timeout waiting for DONE on block %0d", block_index);
                $fatal(1, "FIR block completion timeout");
            end
        end
    endtask

    integer block_index;
    integer k;
    integer n;
    integer block_mismatches;
    logic [31:0] id_readback;
    logic [31:0] status_readback;
    logic [31:0] actual_word;
    logic signed [15:0] actual_sample;

    initial begin
        $display("============================================================");
        $display(" T-1 FIR ACCELERATOR: AXI VIP 1,000-BLOCK RANDOM REGRESSION");
        $display("============================================================");

        rolling_hash = 32'h811C_9DC5;
        rng_state = RNG_SEED;
        blocks_done = 0;
        samples_checked = 0;
        mismatches = 0;

        resetn = 1'b0;
        repeat (20) @(posedge clk);
        resetn = 1'b1;
        repeat (30) @(posedge clk);

        master_agent = new(
            "FIR AXI VIP Master",
            dut.fir_axi_vip_sim_i.axi_vip_0.inst.IF
        );
        master_agent.start_master();

        // Verify IP identity and initialise the accelerator as the C driver does.
        axi_read(FIR_ID, id_readback);
        if (id_readback !== FIR_ID_VALUE) begin
            $display("FAIL: FIR ID expected=0x%08h actual=0x%08h",
                     FIR_ID_VALUE, id_readback);
            $fatal(1, "Incorrect FIR IP ID");
        end
        $display("PASS: FIR IP ID = 0x%08h", id_readback);

        axi_write(FIR_CTRL, CTRL_SOFT_RST);

        for (block_index = 0; block_index < 1000; block_index = block_index + 1) begin
            generate_block(block_index);
            calculate_golden();

            // Match fir_set_coefs(): write all coefficients, then read back.
            for (k = 0; k < 16; k = k + 1)
                axi_write(FIR_COEF_BASE + (k * 4), {16'd0, coef[k]});

            for (k = 0; k < 16; k = k + 1) begin
                axi_read(FIR_COEF_BASE + (k * 4), actual_word);
                if (actual_word !== {{16{coef[k][15]}}, coef[k]}) begin
                    $display("FAIL: coefficient readback block=%0d k=%0d expected=%08h actual=%08h",
                             block_index, k, {{16{coef[k][15]}}, coef[k]}, actual_word);
                    $fatal(1, "Coefficient readback mismatch");
                end
            end

            // Match fir_load(): set/read N, then write all input samples.
            axi_write(FIR_N_SAMPLES, 32'd256);
            axi_read(FIR_N_SAMPLES, actual_word);
            if (actual_word !== 32'd256)
                $fatal(1, "N_SAMPLES readback mismatch on block %0d", block_index);

            for (n = 0; n < 256; n = n + 1)
                axi_write(FIR_IN_BASE + (n * 4), {16'd0, sample_in[n]});

            // Start and poll exactly as the software driver does.
            axi_write(FIR_CTRL, CTRL_START);
            wait_for_done(block_index);

            block_mismatches = 0;
            for (n = 0; n < 256; n = n + 1) begin
                axi_read(FIR_OUT_BASE + (n * 4), actual_word);
                actual_sample = $signed(actual_word[15:0]);

                // The register map requires sign-extended 32-bit output reads.
                if (actual_word !== {{16{actual_sample[15]}}, actual_sample}) begin
                    $display("FAIL: output sign extension block=%0d sample=%0d raw=%08h",
                             block_index, n, actual_word);
                    $fatal(1, "OUT_BUF sign-extension mismatch");
                end

                if (actual_sample !== expected[n]) begin
                    block_mismatches = block_mismatches + 1;
                    mismatches = mismatches + 1;
                    if (mismatches <= 20) begin
                        $display("MISMATCH block=%0d sample=%0d expected=%0d (0x%04h) actual=%0d (0x%04h)",
                                 block_index, n, expected[n], expected[n],
                                 actual_sample, actual_sample);
                    end
                end

                update_hash(actual_sample);
                samples_checked = samples_checked + 1;
            end

            if (block_mismatches != 0) begin
                $display("FAIL: block %0d had %0d output mismatches",
                         block_index, block_mismatches);
                $fatal(1, "FIR output comparison failed");
            end

            blocks_done = blocks_done + 1;
            if (((block_index + 1) % 100) == 0)
                $display("PROGRESS: %0d/1000 blocks, %0d/256000 samples checked, rolling FNV=0x%08h",
                         blocks_done, samples_checked, rolling_hash);
        end

        $display("------------------------------------------------------------");
        $display("Blocks completed : %0d", blocks_done);
        $display("Samples compared : %0d", samples_checked);
        $display("Mismatches       : %0d", mismatches);
        $display("FNV-1a checksum  : 0x%08h", rolling_hash);
        $display("Expected checksum: 0x%08h", EXPECTED_FNV);

        if (blocks_done != 1000 || samples_checked != 256000 || mismatches != 0)
            $fatal(1, "FAIL: incomplete or mismatched regression");
        if (rolling_hash !== EXPECTED_FNV)
            $fatal(1, "FAIL: final FNV-1a checksum mismatch");

        $display("============================================================");
        $display("PASS: 1,000 blocks; 256,000 samples; zero mismatches.");
        $display("PASS: final FNV-1a checksum matches board_random.checksum.");
        $display("============================================================");
        $finish;
    end

    // Global watchdog: deliberately generous for the large AXI transaction count.
    initial begin
        #2_000_000_000;
        $fatal(1, "FAIL: global simulation watchdog expired");
    end

endmodule
