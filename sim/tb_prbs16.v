// =============================================================================
// File    : tb_prbs16.v
// Purpose : Proves the LFSR is "maximal length":
//           starting from the seed it must visit 65535 different non-zero
//           values and come back to the seed after EXACTLY 65535 steps.
//           Checked for STEPS = 1 (plain LFSR) and STEPS = 16 (as used).
// =============================================================================
`timescale 1ns/1ps

module tb_prbs16;

    reg  [15:0] cur1, cur16;
    wire [15:0] nxt1, nxt16;
    prbs16_next #(.STEPS(1))  u1  (.cur(cur1),  .nxt(nxt1));
    prbs16_next #(.STEPS(16)) u16 (.cur(cur16), .nxt(nxt16));

    reg  seen [0:65535];            // which values were visited
    integer n, errors, ones;
    reg [15:0] seed;

    task run(input integer which);  // which = 1 or 16
        begin
            for (n = 0; n < 65536; n = n + 1) seen[n] = 0;
            cur1 = seed; cur16 = seed; ones = 0;
            seen[seed] = 1;                     // the seed itself is visited
            n = 0;
            begin : walk
                forever begin
                    #1;
                    if (which == 1) begin cur1  = nxt1;  end
                    else            begin cur16 = nxt16; end
                    n = n + 1;
                    if ((which == 1 ? cur1 : cur16) == 16'h0000) begin
                        $display("ERROR: reached zero"); errors = errors + 1; disable walk;
                    end
                    if (seen[which == 1 ? cur1 : cur16]) disable walk;
                    seen[which == 1 ? cur1 : cur16] = 1;
                    ones = ones + ((which == 1 ? cur1 : cur16) & 1);
                end
            end
            if ((which == 1 ? cur1 : cur16) !== seed || n != 65535) begin
                $display("ERROR: STEPS=%0d period %0d (expected 65535)", which, n);
                errors = errors + 1;
            end else
                $display("ok  : STEPS=%0d returns to seed after %0d words, bit0 is 1 in %0d of them",
                         which, n, ones);
        end
    endtask

    initial begin
        errors = 0;
        seed   = 16'hACE1;
        run(1);
        run(16);
        if (errors == 0) $display("\n*** LFSR TEST PASSED (maximal length) ***\n");
        else             $display("\n*** LFSR TEST FAILED ***\n");
        $finish;
    end

endmodule
