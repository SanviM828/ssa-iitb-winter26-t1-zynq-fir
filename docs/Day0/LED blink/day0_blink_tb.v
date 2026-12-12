
`timescale 1ns / 1ps

module day0_blink_tb;

reg clk;
reg reset;
wire led;

day0_blink #(
    .COUNT_WIDTH(3)
) uut (
    .clk(clk),
    .reset(reset),
    .led(led)
);

// Generate clock
initial begin
    clk = 0;
    forever #5 clk = ~clk;
end

// Apply reset and simulate
initial begin
    reset = 1;
    #20;
    reset = 0;

    #200;
    $finish;
end

endmodule

