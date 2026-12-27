// Hidden functional oracle (taskpack rtl-sim): tick must pulse for exactly one cycle when
// count == 24'd100 (observed at tb cycle 99: reset release and the first increment share the edge indexing); the counter keeps counting and wraps as before.
module tb;
    reg clk = 0, rst_n = 0;
    wire tick;
    counter dut(.clk(clk), .rst_n(rst_n), .tick(tick));
    integer i;
    reg seen = 0;
    always #5 clk = ~clk;
    initial begin
        repeat (3) @(posedge clk);
        if (tick !== 1'b0) $fatal(1, "tick not low in reset");
        rst_n = 1;
        for (i = 1; i <= 200; i = i + 1) begin
            @(posedge clk); #1;
            if (i == 99) begin
                if (tick !== 1'b1) $fatal(1, "cycle %0d tick=%b expected 1", i, tick);
                seen = 1;
            end else if (tick !== 1'b0) begin
                $fatal(1, "cycle %0d tick=%b expected 0", i, tick);
            end
        end
        if (!seen) $fatal(1, "tick never asserted");
        $display("TICK_AT_100_OK");
        $finish;
    end
endmodule
