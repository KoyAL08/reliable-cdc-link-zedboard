// =============================================================================
// File    : tb_zedboard_top.v
// Project : Reliable CDC link: async FIFO + ECC + retransmission + PRBS checker
// Purpose : Tests the WHOLE board design (top module). We act like a person:
//           move switches, press buttons, look at LEDs, and peek at the
//           counters that the OLED shows.
//
//   Part A  FIFO basics: full, empty, streaming at different speeds
//   Part B  PROTECTION ON : inject 1-bit, 2-bit and lost-word faults
//           -> ECC FIXED / RETRIES count them, OUT ERRORS must stay 0
//   Part C  STRESS (protection ON): many faults, both speeds -> still 0 errors
//   Part D  PROTECTION OFF: the same faults now reach the output
//   Part E  OLED shows the right numbers, BTNC clears everything
//
// In Vivado : add as a SIMULATION source, set as top, Tcl Console:  run all
//             Look for "BOARD TOP TEST PASSED" at the end.
// =============================================================================
`timescale 1ns/1ps

module tb_zedboard_top;

    reg        GCLK = 0;            // board clock
    reg        BTNC = 1;            // start with reset button pressed
    reg        BTNU = 0;
    reg  [7:0] SW   = 8'h00;        // all switches OFF
    wire [7:0] LD;
    integer    errors = 0;

    always #5 GCLK = ~GCLK;         // 100 MHz

    wire OLED_CS, OLED_SDIN, OLED_SCLK, OLED_DC, OLED_RES, OLED_VBATC, OLED_VDDC;

    // DEBOUNCE_N = 6 and OLED_MS = 20 keep the simulation short
    zedboard_top #(.DEBOUNCE_N(6), .OLED_MS(20)) dut (
        .GCLK(GCLK), .BTNC(BTNC), .BTNU(BTNU), .SW(SW), .LD(LD),
        .OLED_CS(OLED_CS), .OLED_SDIN(OLED_SDIN), .OLED_SCLK(OLED_SCLK),
        .OLED_DC(OLED_DC), .OLED_RES(OLED_RES), .OLED_VBATC(OLED_VBATC),
        .OLED_VDDC(OLED_VDDC));

    // short names for the counters inside
    wire [15:0] fixed   = dut.u_rx.fix_cnt;
    wire [15:0] retries = dut.u_rx.retry_cnt;
    wire [15:0] outerr  = dut.u_chk.err_words;
    wire [31:0] goodw   = dut.u_chk.words_ok;

    // a switch that BOUNCES like a real one, then settles
    task bounce_sw(input integer idx, input val);
        integer j;
        begin
            for (j = 0; j < 5; j = j + 1) begin
                SW[idx] = val;  #37;
                SW[idx] = ~val; #23;
            end
            SW[idx] = val;
        end
    endtask

    task flip_sw(input integer idx);        // flip a switch to the other side
        bounce_sw(idx, ~SW[idx]);
    endtask

    task press_btnu;                        // press (with bounce) and release
        integer j;
        begin
            for (j = 0; j < 4; j = j + 1) begin BTNU = 1; #31; BTNU = 0; #17; end
            BTNU = 1; #3000; BTNU = 0;
        end
    endtask

    task expect_led(input integer idx, input val, input [8*48-1:0] msg);
        begin
            if (LD[idx] !== val) begin
                $display("[%0d ns] FAIL: LD%0d=%b expected %b  (%0s)", $time, idx, LD[idx], val, msg);
                errors = errors + 1;
            end else
                $display("[%0d ns] ok  : LD%0d=%b  %0s", $time, idx, LD[idx], msg);
        end
    endtask

    task expect_num(input integer got, input integer want, input [8*48-1:0] msg);
        begin
            if (got != want) begin
                $display("[%0d ns] FAIL: %0s = %0d, expected %0d", $time, msg, got, want);
                errors = errors + 1;
            end else
                $display("[%0d ns] ok  : %0s = %0d", $time, msg, got);
        end
    endtask

    integer k, g0, n_flip, n_retry;

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("zedboard_top.vcd");
            $dumpvars(0, tb_zedboard_top);
        end

        // ================= Part A: FIFO basics =================
        #100 BTNC = 0;
        wait (dut.locked == 1'b1);
        #1000;
        expect_led(1, 1'b1, "FIFO empty after reset");
        expect_led(0, 1'b0, "FIFO not full after reset");

        SW[0] = 1; #2000;                        // sender only
        expect_led(0, 1'b1, "sender only -> FIFO full");
        SW[4] = 1; #10;
        if (LD !== 8'hFF) begin $display("FAIL: fill bar = %b", LD); errors = errors + 1; end
        else $display("[%0d ns] ok  : fill bar view = 11111111 (16 words)", $time);
        SW[4] = 0;

        SW[0] = 0; SW[1] = 1; #2000;             // receiver only
        expect_led(1, 1'b1, "receiver only -> FIFO empty");

        // ================= Part B: PROTECTION ON =================
        SW[5] = 1;                               // protection ON
        SW[0] = 1; #100_000;
        SW[2] = 1; #50_000;                      // slow sender
        SW[2] = 0; SW[3] = 1; #50_000;           // slow receiver
        SW[3] = 0; #20_000;
        expect_led(6, 1'b0, "streaming: no output error");
        $display("          good words so far: %0d", goodw);

        flip_sw(7); #20_000;                     // 1-bit error
        expect_num(fixed,   1, "ECC FIXED after SW7 (1-bit error)");
        expect_num(retries, 0, "RETRIES after SW7");
        expect_num(outerr,  0, "OUT ERRORS after SW7");
        expect_led(2, 1'b1, "LD2 = ECC fixed a bit");

        press_btnu; #20_000;                     // 2-bit error
        expect_num(retries, 1, "RETRIES after BTNU (2-bit error)");
        expect_num(outerr,  0, "OUT ERRORS after BTNU");
        expect_led(3, 1'b1, "LD3 = a word was re-sent");

        flip_sw(6); #20_000;                     // lost word
        expect_num(retries, 2, "RETRIES after SW6 (lost word)");
        expect_num(outerr,  0, "OUT ERRORS after SW6");
        expect_led(6, 1'b0, "LD6 = no output error");

        // ================= Part C: STRESS, protection ON =================
        // faults spaced 12 us apart, at all 4 speed combinations
        n_flip = 1;  n_retry = 2;
        for (k = 0; k < 24; k = k + 1) begin
            SW[2] = k[3];  SW[3] = k[4];         // change speeds now and then
            case (k % 3)
                0: begin flip_sw(7); n_flip  = n_flip  + 1; end
                1: begin press_btnu; n_retry = n_retry + 1; end
                2: begin flip_sw(6); n_retry = n_retry + 1; end
            endcase
            #12_000;
        end
        SW[2] = 0; SW[3] = 0; #20_000;
        expect_num(fixed,   n_flip,  "stress: ECC FIXED = 1-bit faults injected");
        expect_num(retries, n_retry, "stress: RETRIES = 2-bit + lost faults");
        expect_num(outerr,  0,       "stress: OUT ERRORS still 0");

        // faults close together (resend while resending) -> still no errors
        flip_sw(6); #400; press_btnu; flip_sw(6); #300; flip_sw(7); press_btnu;
        #30_000;
        expect_num(outerr, 0, "burst of faults: OUT ERRORS still 0");
        g0 = goodw; #20_000;
        if (goodw > g0 + 200) $display("[%0d ns] ok  : data still flowing after burst (+%0d words)", $time, goodw - g0);
        else begin $display("FAIL: data stopped after burst"); errors = errors + 1; end

        // ================= Part D: PROTECTION OFF =================
        SW[5] = 0; #5000;
        flip_sw(7); #20_000;
        expect_num(outerr, 1, "OFF: 1-bit error reaches the output");
        expect_led(6, 1'b1, "LD6 = output error");
        press_btnu; #20_000;
        expect_num(outerr, 2, "OFF: 2-bit error reaches the output");
        flip_sw(6); #20_000;
        expect_num(outerr, 3, "OFF: lost word reaches the output");
        expect_num(dut.u_chk.lost_err, 1, "OFF: checker saw the lost word");

        // ================= Part E: OLED and reset =================
        wait (dut.u_oled.page == 2'd1);          // a new screen has started
        #1000;
        expect_num(dut.u_oled.s_err,   3, "OLED: OUT ERRORS");
        expect_num(dut.u_oled.s_fix,   fixed,   "OLED: ECC FIXED");
        expect_num(dut.u_oled.s_retry, retries, "OLED: RETRIES");
        expect_num(dut.u_oled.s_on,    0, "OLED: protection OFF shown");
        expect_num(dut.u_oled.s_stat,  2, "OLED: status ERR!");
        expect_num(OLED_VDDC,  0, "OLED logic power on");
        expect_num(OLED_VBATC, 0, "OLED display power on");

        BTNC = 1; #200; BTNC = 0; #20_000;       // reset (switches stay as they are)
        expect_num(outerr,  0, "after BTNC: OUT ERRORS");
        expect_num(fixed,   0, "after BTNC: ECC FIXED");
        expect_num(retries, 0, "after BTNC: RETRIES");
        expect_led(6, 1'b0, "after BTNC: LD6 off");

        if (errors == 0) $display("\n*** BOARD TOP TEST PASSED ***\n");
        else             $display("\n*** BOARD TOP TEST FAILED: %0d ***\n", errors);
        $finish;
    end

    initial begin
        #20_000_000;
        $display("ERROR: timeout");
        $finish;
    end

endmodule
