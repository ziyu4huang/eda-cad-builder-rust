// SPDX-License-Identifier: Apache-2.0
// uart_tx — 8N1 UART transmitter (reference solution, taskpack uart-tx).
// Bit timing: every bit lasts CLKS_PER_BIT cycles counted from the accept edge E0;
// START spans [E0, E0+B), data[k] spans [E0+B(k+1), E0+B(k+2)) LSB first, STOP the
// last B cycles; busy rises on the accept edge and drops only at the end of STOP.
module uart_tx #(parameter CLKS_PER_BIT = 8)
                (input wire clk, input wire rst_n, input wire start,
                 input wire [7:0] data, output wire txd, output wire busy);
    localparam [1:0] S_IDLE = 2'd0, S_START = 2'd1, S_DATA = 2'd2, S_STOP = 2'd3;
    localparam CNT_W = (CLKS_PER_BIT <= 2) ? 1 : $clog2(CLKS_PER_BIT);

    reg [1:0]       state;
    reg [CNT_W-1:0] clkcnt;
    reg [2:0]       bitcnt;   // data bits still to send after the current one
    reg [7:0]       shreg;
    reg             tx_r, busy_r;

    wire bit_done = (clkcnt == CLKS_PER_BIT - 1);

    always @(posedge clk) begin
        if (!rst_n) begin
            state  <= S_IDLE;
            clkcnt <= {CNT_W{1'b0}};
            bitcnt <= 3'd0;
            shreg  <= 8'h00;
            tx_r   <= 1'b1;
            busy_r <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx_r   <= 1'b1;
                    busy_r <= 1'b0;
                    clkcnt <= {CNT_W{1'b0}};
                    bitcnt <= 3'd0;
                    if (start) begin          // accept only when idle
                        shreg  <= data;
                        state  <= S_START;
                        tx_r   <= 1'b0;       // START bit from the accept edge
                        busy_r <= 1'b1;
                    end
                end
                S_START: begin
                    if (bit_done) begin
                        state  <= S_DATA;
                        clkcnt <= {CNT_W{1'b0}};
                        tx_r   <= shreg[0];   // data[0] first (LSB first)
                        shreg  <= {1'b0, shreg[7:1]};
                        bitcnt <= 3'd7;
                    end else
                        clkcnt <= clkcnt + 1'b1;
                end
                S_DATA: begin
                    if (bit_done) begin
                        clkcnt <= {CNT_W{1'b0}};
                        if (bitcnt == 3'd0) begin
                            state <= S_STOP;  // all 8 data bits sent
                            tx_r  <= 1'b1;    // STOP bit
                        end else begin
                            tx_r   <= shreg[0];
                            shreg  <= {1'b0, shreg[7:1]};
                            bitcnt <= bitcnt - 3'd1;
                        end
                    end else
                        clkcnt <= clkcnt + 1'b1;
                end
                default: begin                // S_STOP
                    if (bit_done) begin
                        state   <= S_IDLE;
                        clkcnt  <= {CNT_W{1'b0}};
                        tx_r    <= 1'b1;
                        busy_r  <= 1'b0;      // busy drops at the end of the stop bit
                    end else
                        clkcnt <= clkcnt + 1'b1;
                end
            endcase
        end
    end

    assign txd  = tx_r;
    assign busy = busy_r;
endmodule
