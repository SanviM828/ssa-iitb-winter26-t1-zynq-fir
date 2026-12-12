
module day0_blink #(
    parameter COUNT_WIDTH = 26
)(
    input wire clk,
    input wire reset,
    output wire led
);

reg [COUNT_WIDTH-1:0] counter;

always @(posedge clk) begin
    if (reset)
        counter <= 0;
    else
        counter <= counter + 1'b1;
end

assign led = counter[COUNT_WIDTH-1];

endmodule

