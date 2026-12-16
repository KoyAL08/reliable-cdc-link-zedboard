// =============================================================================
// File    : tb_secded.v
// Purpose : Tests the ECC encoder + decoder (secded.v)
//   For many random payloads:
//     * no error          -> payload unchanged, no flags
//     * EVERY 1-bit error -> (all 29 positions) corrected, flag "single"
//     * EVERY 2-bit error -> (all 406 pairs)    detected,  flag "uncorr"
// In Vivado: set as simulation top, Run Behavioral Simulation, type  run all
// Expected : *** ECC TEST PASSED ***
// =============================================================================
`timescale 1ns/1ps

module tb_secded;

    reg  [22:0] d;
    wire [28:0] c;
    reg  [28:0] err;                        // which codeword bits we flip
    wire [22:0] d_fix, d_raw;
    wire        single, uncorr;

    secded_enc u_enc (.d(d), .c(c));
    secded_dec u_dec  (.c(c ^ err), .fix_en(1'b1), .d(d_fix),          // correcting
                       .single(single), .uncorr(uncorr));
    secded_dec u_dec0 (.c(c ^ err), .fix_en(1'b0), .d(d_raw),          // pass-through
                       .single(), .uncorr());

    integer t, a, b, errors = 0, checks = 0;

    initial begin
        for (t = 0; t < 300; t = t + 1) begin
            d = $random;
            // ---- no error ----
            err = 29'd0;  #1;  checks = checks + 1;
            if (d_fix !== d || d_raw !== d || single || uncorr) begin
                errors = errors + 1;
                $display("FAIL no-error: d=%h fix=%h s=%b u=%b", d, d_fix, single, uncorr);
            end
            // ---- every single-bit error ----
            for (a = 0; a < 29; a = a + 1) begin
                err = 29'd1 << a;  #1;  checks = checks + 1;
                if (d_fix !== d || !single || uncorr) begin
                    errors = errors + 1;
                    $display("FAIL 1-bit pos %0d: d=%h fix=%h s=%b u=%b", a, d, d_fix, single, uncorr);
                end
            end
            // ---- every double-bit error (first 30 payloads) ----
            if (t < 30)
                for (a = 0; a < 29; a = a + 1)
                    for (b = a + 1; b < 29; b = b + 1) begin
                        err = (29'd1 << a) | (29'd1 << b);  #1;  checks = checks + 1;
                        if (single || !uncorr) begin
                            errors = errors + 1;
                            $display("FAIL 2-bit pos %0d,%0d: s=%b u=%b", a, b, single, uncorr);
                        end
                    end
        end
        if (errors == 0) $display("\n*** ECC TEST PASSED: %0d cases (all 1-bit fixed, all 2-bit detected) ***\n", checks);
        else             $display("\n*** ECC TEST FAILED: %0d of %0d ***\n", errors, checks);
        $finish;
    end

endmodule
