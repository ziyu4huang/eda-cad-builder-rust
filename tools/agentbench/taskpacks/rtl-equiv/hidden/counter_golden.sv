// Hidden golden reference for taskpack rtl-equiv — never copied into the agent workdir.
module counter(input wire clk, input wire rst_n, input wire enable, output wire tick);
    reg [23:0] count;
    always @(posedge clk) begin
        if (!rst_n)
            count <= 24'd0;
        else if (enable)
            count <= count + 24'd1;
    end
    assign tick = count[23];
endmodule
