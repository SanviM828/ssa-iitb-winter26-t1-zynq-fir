// SPDX-License-Identifier: Apache-2.0
`timescale 1ns / 1ps

module fir_datapath (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  clear,

    input  wire                  in_valid,
    input  wire signed [15:0]    in_sample,

    input  wire [255:0]          coef_flat,

    output reg                   out_valid,
    output reg signed [15:0]     out_sample
);

    // ---------------------------------------------------------------------
    // Sample history
    // hist[0]  = previous sample
    // hist[14] = sample from 15 positions earlier
    //
    // Tap 0 uses the current input sample.
    // Tap 15 uses hist[14].
    // ---------------------------------------------------------------------

    reg signed [15:0] hist [0:14];

    wire signed [15:0] sample_tap [0:15];
    wire signed [15:0] coefficient [0:15];
    wire signed [31:0] product [0:15];

    genvar g;

    generate
        for (g = 0; g < 16; g = g + 1) begin : GEN_MULTIPLIERS

            assign coefficient[g] =
                $signed(coef_flat[g*16 +: 16]);

            if (g == 0) begin : GEN_CURRENT_SAMPLE
                assign sample_tap[g] = in_sample;
            end
            else begin : GEN_HISTORY_SAMPLE
                assign sample_tap[g] = hist[g-1];
            end

            assign product[g] =
                $signed(sample_tap[g]) *
                $signed(coefficient[g]);

        end
    endgenerate

    // ---------------------------------------------------------------------
    // Pipeline stage 0: register the 16 multiplier products.
    // All products are sign-extended to 36 bits.
    // ---------------------------------------------------------------------

    reg signed [35:0] p [0:15];

    // ---------------------------------------------------------------------
    // Pipeline stage 1: 16 products -> 8 pairwise sums.
    // ---------------------------------------------------------------------

    reg signed [35:0] s1 [0:7];

    // ---------------------------------------------------------------------
    // Pipeline stage 2: 8 sums -> 4 sums.
    // ---------------------------------------------------------------------

    reg signed [35:0] s2 [0:3];

    // ---------------------------------------------------------------------
    // Pipeline stage 3: 4 sums -> 2 sums.
    // ---------------------------------------------------------------------

    reg signed [35:0] s3 [0:1];

    // ---------------------------------------------------------------------
    // Pipeline stage 4: 2 sums -> final 36-bit accumulator.
    // ---------------------------------------------------------------------

    reg signed [35:0] s4 [0:0];

    // Five valid stages: multiplier register + four adder levels.
    reg [4:0] valid_pipe;

    integer i;

    wire signed [35:0] rounded_acc;
    wire signed [35:0] scaled_value;

    always @(posedge clk) begin

        if (!rst_n || clear) begin

            // Clear sample history.
            for (i = 0; i < 15; i = i + 1)
                hist[i] <= 16'sd0;

            // Clear pipeline registers.
            for (i = 0; i < 16; i = i + 1)
                p[i] <= 36'sd0;

            for (i = 0; i < 8; i = i + 1)
                s1[i] <= 36'sd0;

            for (i = 0; i < 4; i = i + 1)
                s2[i] <= 36'sd0;

            for (i = 0; i < 2; i = i + 1)
                s3[i] <= 36'sd0;

            s4[0] <= 36'sd0;

            valid_pipe <= 5'b00000;

            out_valid  <= 1'b0;
            out_sample <= 16'sd0;

        end
        else begin

            // -------------------------------------------------------------
            // Stage 0: capture multiplier products and update history.
            // -------------------------------------------------------------

            if (in_valid) begin

                for (i = 0; i < 16; i = i + 1)
                    p[i] <= {{4{product[i][31]}}, product[i]};

                // Shift newest sample into history.
                for (i = 14; i > 0; i = i - 1)
                    hist[i] <= hist[i-1];

                hist[0] <= in_sample;

            end

            // -------------------------------------------------------------
            // Stage 1: first adder-tree level.
            // -------------------------------------------------------------

            for (i = 0; i < 8; i = i + 1)
                s1[i] <= p[2*i] + p[2*i+1];

            // -------------------------------------------------------------
            // Stage 2: second adder-tree level.
            // -------------------------------------------------------------

            for (i = 0; i < 4; i = i + 1)
                s2[i] <= s1[2*i] + s1[2*i+1];

            // -------------------------------------------------------------
            // Stage 3: third adder-tree level.
            // -------------------------------------------------------------

            for (i = 0; i < 2; i = i + 1)
                s3[i] <= s2[2*i] + s2[2*i+1];

            // -------------------------------------------------------------
            // Stage 4: final adder-tree level.
            // -------------------------------------------------------------

            s4[0] <= s3[0] + s3[1];

            // Track the corresponding sample through the pipeline.
            valid_pipe <= {valid_pipe[3:0], in_valid};

            // -------------------------------------------------------------
            // Output stage: rounding, scaling and saturation.
            // -------------------------------------------------------------

            out_valid <= valid_pipe[4];

            if (valid_pipe[4]) begin

                if (scaled_value > 36'sd32767)
                    out_sample <= 16'sh7FFF;

                else if (scaled_value < -36'sd32768)
                    out_sample <= 16'h8000;

                else
                    out_sample <= scaled_value[15:0];

            end

        end
    end

    // ---------------------------------------------------------------------
    // Rounding and arithmetic scaling.
    //
    // Add 2^14, then perform an arithmetic right shift by 15.
    // ---------------------------------------------------------------------

    //wire signed [35:0] rounded_acc;
    //wire signed [35:0] scaled_value;

    assign rounded_acc = s4[0] + 36'sd16384;
    assign scaled_value = rounded_acc >>> 15;

endmodule