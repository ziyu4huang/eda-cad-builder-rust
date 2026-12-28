// Hidden functional oracle (taskpack uart-tx): 8N1 UART transmitter, CLKS_PER_BIT = 8
// (the default parameter). One frame is 10 bits x 8 cycles = 80 cycles measured from the
// accept edge E0. The tb drives start for exactly one cycle with data valid (the DUT
// accepts on the edge that ends that cycle = E0) and samples txd at the middle cycle of
// every bit: bit b spans [E0+80b, E0+80(b+1)) and is sampled 1 ns after its 4th (middle)
// clock edge, i.e. at E0+80b+41. busy must rise on the accept cycle and fall only after
// the stop bit; a start pulse driven (with different data) during a data bit must be
// IGNORED. Wrong bit order (MSB first), off-by-one bit durations, early busy deassertion
// and an accepted start-during-busy all fail with $fatal.
module tb;
    reg clk = 0, rst_n = 0, start = 0;
    reg [7:0] data = 8'h00;
    wire txd, busy;
    uart_tx dut(.clk(clk), .rst_n(rst_n), .start(start), .data(data), .txd(txd), .busy(busy));
    always #5 clk = ~clk;

    integer f, i;
    reg [7:0] byte, sh;
    initial begin
        repeat (4) @(posedge clk); #1;
        if (txd !== 1'b1) $fatal(1, "txd not idle (1) after reset");
        if (busy !== 1'b0) $fatal(1, "busy not low after reset");
        rst_n = 1;
        for (f = 0; f < 5; f = f + 1) begin
            if (f == 0) byte = 8'h55;
            else if (f == 1) byte = 8'ha7;
            else if (f == 2) byte = 8'h00;
            else if (f == 3) byte = 8'hff;
            else byte = 8'h01;
            @(posedge clk); #1;              // one full idle cycle between frames
            if (busy !== 1'b0) $fatal(1, "frame %0d: busy not idle before start", f);
            if (txd !== 1'b1) $fatal(1, "frame %0d: line not idle before start", f);
            data = byte;
            start = 1;
            @(posedge clk); #1;              // accept edge E0: the DUT samples start/data
            start = 0;
            if (busy !== 1'b1) $fatal(1, "frame %0d: busy did not rise on the accept cycle", f);
            repeat (4) @(posedge clk); #1;   // middle cycle of the START bit
            if (txd !== 1'b0) $fatal(1, "frame %0d: START bit txd=%b", f, txd);
            if (busy !== 1'b1) $fatal(1, "frame %0d: busy low during the START bit", f);
            sh = byte;
            for (i = 0; i < 8; i = i + 1) begin
                if (f == 1 && i == 4) begin
                    // start pulse while busy (with different data): must be ignored, and
                    // the frame must keep sending the byte latched at the accept edge
                    data = 8'h3c;
                    start = 1;
                    @(posedge clk); #1;
                    start = 0;
                    repeat (7) @(posedge clk); #1;   // realign to the mid-bit sample
                end else begin
                    repeat (8) @(posedge clk); #1;
                end
                if (txd !== sh[0]) $fatal(1, "frame %0d data bit %0d: txd=%b expected %b (MSB-first order?)", f, i, txd, sh[0]);
                if (busy !== 1'b1) $fatal(1, "frame %0d: busy low during data bit %0d", f, i);
                sh = sh >> 1;
            end
            repeat (8) @(posedge clk); #1;   // middle cycle of the STOP bit
            if (txd !== 1'b1) $fatal(1, "frame %0d: STOP bit txd=%b", f, txd);
            repeat (3) @(posedge clk); #1;   // late in the stop bit: still busy
            if (busy !== 1'b1) $fatal(1, "frame %0d: busy deasserted before the stop bit ended", f);
            @(posedge clk); #1;              // end of the stop bit: busy must drop here
            if (busy !== 1'b0) $fatal(1, "frame %0d: busy still high after the stop bit", f);
            if (txd !== 1'b1) $fatal(1, "frame %0d: line not idle after the stop bit", f);
        end
        @(posedge clk); #1;
        if (busy !== 1'b0 || txd !== 1'b1) $fatal(1, "not idle after the last frame");
        $display("UART_TX_OK");
        $finish;
    end
endmodule
