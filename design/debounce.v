// =============================================================================
// File    : debounce.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : SWITCH DEBOUNCER  (LUT-optimized version)
//
// WHY
//   A mechanical switch does not change cleanly. When you flip it, the contact
//   bounces: 0 1 0 1 1 0 1 1 1 ... for a few milliseconds. At 100 MHz the FPGA
//   would see every bounce as a separate flip -> SW7 would inject several
//   errors instead of one.
//
// HOW
//   The output only follows the input after the input has stayed at the new
//   value for 3 "ticks" in a row. Any bounce resets the count.
//   'tick' is a 1-clock pulse that comes from ONE shared prescaler counter
//   (in link_tx.v), every 2^(N-1) clocks:
//      N = 20 at 100 MHz -> tick every ~5.2 ms -> steady for 10.5 .. 15.7 ms
//
// LUT OPTIMIZATION
//   Old version: every debouncer had its own 20-bit counter (~25 LUTs each).
//   New version: the 20-bit timing is done ONCE in a shared prescaler, and
//   each debouncer only keeps a 2-bit tick counter (~3 LUTs each).
//
//   valid = 0 after reset until the first stable value is known.
//   (The user of this block ignores changes while valid is 0, so a switch
//    that was already ON during reset is NOT seen as a flip.)
//
// The input must already be synchronized (sync_2ff) to this clock.
// =============================================================================
`timescale 1ns/1ps

module debounce (
    input  wire clk,
    input  wire rst_n,                  // active-low reset (this clock domain)
    input  wire tick,                   // 1-clock pulse from the shared prescaler
    input  wire in,                     // synchronized, but still bouncing
    output reg  out,                    // clean, debounced value
    output reg  valid                   // 1 once 'out' holds a real value
);

    reg [1:0] cnt;                      // how many ticks 'in' has been steady (0..3)
    reg       in_d;                     // 'in' one clock ago

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt   <= 2'd0;
            in_d  <= 1'b0;
            out   <= 1'b0;
            valid <= 1'b0;
        end else begin
            in_d <= in;
            if (in != in_d)
                cnt <= 2'd0;            // input moved (a bounce): start again
            else if (tick && cnt != 2'd3)
                cnt <= cnt + 2'd1;      // steady: count ticks, stop at 3

            if (cnt == 2'd3 && in == in_d) begin   // steady for 3 ticks
                out   <= in;            // accept the value
                valid <= 1'b1;          // now we know the real switch position
            end
        end
    end

endmodule
