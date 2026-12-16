// =============================================================================
// File    : tb_oled_ctrl.v
// Purpose : Tests the Pmod OLED driver. A model of the OLED chip (SSD1306)
//           receives every SPI byte, checks the power-on order, rebuilds the
//           128 x 32 screen in memory, reads the text back, and DRAWS the
//           screen in the Tcl Console with '#' for lit pixels.
//
// In Vivado: set as simulation top, Run Behavioral Simulation, type  run all
//            Look for the screen picture and "OLED TEST PASSED".
// =============================================================================
`timescale 1ns/1ps

module tb_oled_ctrl;

    reg clk = 0, rst_n = 0;
    always #13.5 clk = ~clk;                // 37.037 MHz

    reg  [4:0]  fill = 5'd16;
    reg  [15:0] fix_cnt = 16'd0, retry_cnt = 16'd0, err_cnt = 16'd0;
    reg         prot = 1'b1, any_err = 1'b0, pass = 1'b0;
    wire cs, sdin, sclk, dc, res, vbatc, vddc;
    integer errors = 0;

    // MS_CYCLES = 20: "1 ms" lasts only 20 clocks, so the test is fast
    oled_ctrl #(.MS_CYCLES(20)) dut (
        .clk(clk), .rst_n(rst_n), .fill(fill), .prot(prot), .fix_cnt(fix_cnt),
        .retry_cnt(retry_cnt), .err_cnt(err_cnt), .any_err(any_err),
        .pass(pass), .oled_cs(cs), .oled_sdin(sdin), .oled_sclk(sclk),
        .oled_dc(dc), .oled_res(res), .oled_vbatc(vbatc), .oled_vddc(vddc));

    // ===================== OLED chip model =====================
    reg [7:0] ram [0:511];                  // 4 pages x 128 columns
    reg [7:0] shreg;
    integer   nb = 0;                       // bits received in this byte
    integer   cur_page = 0, cur_col = 0;
    integer   ncmd = 0, ndata = 0;
    reg [7:0] cmds [0:63];                  // first commands, for checking
    reg       vdd_was_on_at_first_cmd, vbat_on_before_F1, vbat_on_at_AF;
    reg       res_pulsed = 0;
    integer   i;
    initial for (i = 0; i < 512; i = i + 1) ram[i] = 8'h00;

    always @(negedge res) if (!vddc) res_pulsed = 1;

    always @(posedge sclk) if (!cs) begin
        shreg = {shreg[6:0], sdin};
        nb = nb + 1;
        if (nb == 8) begin
            nb = 0;
            if (!dc) begin                  // ---- command byte ----
                if (ncmd < 64) cmds[ncmd] = shreg;
                if (ncmd == 0) vdd_was_on_at_first_cmd = !vddc;
                if (shreg == 8'hF1) vbat_on_before_F1 = !vbatc;
                if (shreg == 8'hAF) vbat_on_at_AF = !vbatc;
                ncmd = ncmd + 1;
                if (shreg[7:4] == 4'hB) cur_page = shreg[1:0];
                if (shreg[7:4] == 4'h0) cur_col = (cur_col & 8'hF0) | shreg[3:0];
                if (shreg[7:4] == 4'h1) cur_col = (cur_col & 8'h0F) | (shreg[3:0] << 4);
            end else begin                  // ---- pixel byte ----
                ram[cur_page * 128 + cur_col] = shreg;
                cur_col = (cur_col + 1) % 128;
                ndata = ndata + 1;
            end
        end
    end
    always @(posedge cs) nb = 0;            // byte boundary

    // ===================== read the text back =====================
    function [39:0] glyph;                  // same 5x7 font as the design
        input [7:0] c;
        case (c)
            "0": glyph = 40'h3E_51_49_45_3E;   "1": glyph = 40'h00_42_7F_40_00;
            "2": glyph = 40'h42_61_51_49_46;   "3": glyph = 40'h21_41_45_4B_31;
            "4": glyph = 40'h18_14_12_7F_10;   "5": glyph = 40'h27_45_45_45_39;
            "6": glyph = 40'h3C_4A_49_49_30;   "7": glyph = 40'h01_71_09_05_03;
            "8": glyph = 40'h36_49_49_49_36;   "9": glyph = 40'h06_49_49_29_1E;
            "A": glyph = 40'h7E_11_11_11_7E;   "C": glyph = 40'h3E_41_41_41_22;
            "D": glyph = 40'h7F_41_41_22_1C;   "E": glyph = 40'h7F_49_49_49_41;
            "F": glyph = 40'h7F_09_09_09_01;   "I": glyph = 40'h00_41_7F_41_00;
            "L": glyph = 40'h7F_40_40_40_40;   "N": glyph = 40'h7F_04_08_10_7F;
            "O": glyph = 40'h3E_41_41_41_3E;   "P": glyph = 40'h7F_09_09_09_06;
            "R": glyph = 40'h7F_09_19_29_46;   "S": glyph = 40'h46_49_49_49_31;
            "T": glyph = 40'h01_01_7F_01_01;   "U": glyph = 40'h3F_40_40_40_3F;
            "X": glyph = 40'h63_14_08_14_63;   "!": glyph = 40'h00_00_5F_00_00;
            default: glyph = 40'h00_00_00_00_00;
        endcase
    endfunction

    // which character is drawn at line p, position k?  ("?" if none matches)
    function [7:0] read_char;
        input integer p, k;
        integer base, t;
        reg [39:0] got;
        begin
            base = p * 128 + k * 8;
            got = {ram[base+1], ram[base+2], ram[base+3], ram[base+4], ram[base+5]};
            read_char = "?";
            for (t = 32; t < 91; t = t + 1)
                if (glyph(t) == got && read_char == "?") read_char = t;
        end
    endfunction

    reg [8*16-1:0] line;
    task check_line(input integer p, input [8*16-1:0] want);
        integer k;
        begin
            for (k = 0; k < 16; k = k + 1) line[8*(15-k) +: 8] = read_char(p, k);
            if (line !== want) begin
                $display("FAIL: line %0d = \"%s\", expected \"%s\"", p, line, want);
                errors = errors + 1;
            end else
                $display("ok  : line %0d = \"%s\"", p, line);
        end
    endtask

    // draw the screen with '#' (as stored in OLED memory)
    task draw;
        integer p, y, x;
        reg [8*128-1:0] row;
        begin
            $display("+--------------------------------------------------------------------------------------------------------------------------------+");
            for (p = 0; p < 4; p = p + 1)
                for (y = 0; y < 8; y = y + 1) begin
                    for (x = 0; x < 128; x = x + 1)
                        row[8*(127-x) +: 8] = ram[p*128 + x][y] ? "#" : " ";
                    $display("|%s|", row);
                end
            $display("+--------------------------------------------------------------------------------------------------------------------------------+");
        end
    endtask

    task wait_frame;                        // wait for 2 more full screens
        integer start;
        begin
            start = ndata;
            wait (ndata >= start + 1024);
        end
    endtask

    // ===================== the test =====================
    integer j;
    reg [7:0] want_init [0:11];
    initial begin
        want_init[0]=8'hAE; want_init[1]=8'h8D; want_init[2]=8'h14; want_init[3]=8'hD9;
        want_init[4]=8'hF1; want_init[5]=8'h81; want_init[6]=8'h0F; want_init[7]=8'hA1;
        want_init[8]=8'hC8; want_init[9]=8'hDA; want_init[10]=8'h20; want_init[11]=8'hAF;

        #100 rst_n = 1;

        // ---- screen 1: running, no errors ----
        wait_frame;
        for (j = 0; j < 12; j = j + 1)
            if (cmds[j] !== want_init[j]) begin
                $display("FAIL: init command %0d = %h, expected %h", j, cmds[j], want_init[j]);
                errors = errors + 1;
            end
        if (errors == 0) $display("ok  : init commands AE 8D 14 D9 F1 81 0F A1 C8 DA 20 AF in order");
        if (!vdd_was_on_at_first_cmd) begin $display("FAIL: VDD not on before first command"); errors = errors + 1; end
        else $display("ok  : VDD switched on before the first command");
        if (!res_pulsed)              begin $display("FAIL: no RES pulse"); errors = errors + 1; end
        else $display("ok  : RES pulse given after VDD on");
        if (vbat_on_before_F1)        begin $display("FAIL: VBAT on too early"); errors = errors + 1; end
        if (!vbat_on_at_AF)           begin $display("FAIL: VBAT not on at display ON"); errors = errors + 1; end
        else $display("ok  : VBAT switched on after charge pump, before display ON");

        check_line(0, "FIFO 16 ON  RUN ");
        check_line(1, "ECC FIXED  00000");
        check_line(2, "RETRIES    00000");
        check_line(3, "OUT ERRORS 00000");
        draw;

        // ---- screen 2: errors ----
        fill = 5'd3;  fix_cnt = 16'd28;  retry_cnt = 16'd3;  err_cnt = 16'd1;
        prot = 1'b0;  any_err = 1'b1;
        wait_frame;
        check_line(0, "FIFO 03 OFF ERR!");
        check_line(1, "ECC FIXED  00028");
        check_line(2, "RETRIES    00003");
        check_line(3, "OUT ERRORS 00001");
        draw;

        // ---- screen 3: pass, big numbers ----
        fill = 5'd10;  fix_cnt = 16'd65535;  retry_cnt = 16'd1234;  err_cnt = 16'd907;
        prot = 1'b1;  any_err = 1'b0;  pass = 1'b1;
        wait_frame;
        check_line(0, "FIFO 10 ON  PASS");
        check_line(1, "ECC FIXED  65535");
        check_line(2, "RETRIES    01234");
        check_line(3, "OUT ERRORS 00907");

        if (errors == 0) $display("\n*** OLED TEST PASSED ***\n");
        else             $display("\n*** OLED TEST FAILED: %0d ***\n", errors);
        $finish;
    end

    initial begin #50_000_000; $display("ERROR: timeout"); $finish; end

endmodule
