// =============================================================================
// File    : oled_ctrl.v
// Project : Asynchronous FIFO with Built-In LFSR Data Integrity Checker
// Purpose : Drives the Digilent Pmod OLED (128 x 32 pixels, SSD1306 chip)
//           and shows the checker results as 4 lines of text:
//
//               +----------------+
//               |FIFO 16 ON  PASS|   fill level, protection ON/OFF, status
//               |ECC FIXED  00001|   words repaired by ECC (1-bit errors)
//               |RETRIES    00002|   words re-sent (lost / 2-bit errors)
//               |OUT ERRORS 00000|   errors that reached the output
//               +----------------+
//           status = PASS (1M+ good words, no error) / ERR! (any error)
//                    / RUN  (running, not yet 1M words)
//           With protection ON, OUT ERRORS stays 0 even while you inject
//           faults: ECC FIXED and RETRIES show the repairs instead.
//
// HOW THE OLED IS TALKED TO  (SPI, one direction only)
//   CS   = 0 while a byte is sent          SCLK = clock, data read on rising edge
//   SDIN = data bit (MSB first)            DC   = 0: command byte, 1: pixel byte
//   RES  = 0 resets the OLED chip
//   VDDC = 0 turns ON logic power,  VBATC = 0 turns ON display power
//
// POWER-ON SEQUENCE (from the Pmod OLED reference manual / SSD1306 datasheet)
//   VDD on -> wait 1 ms -> display OFF (AE) -> reset pulse -> charge pump on
//   (8D 14) -> pre-charge (D9 F1) -> VBAT on -> wait 100 ms -> contrast (81 0F)
//   -> flip so text is upright (A1, C8) -> COM config (DA 20) -> display ON (AF)
//
// PIXELS
//   The screen is 4 "pages" (rows of 8 pixels) x 128 columns. One byte = one
//   column of 8 pixels in a page, bit 0 = top pixel. A text character is
//   8 columns wide (5 columns of font + 3 blank), so 16 characters per line.
//   The whole screen (4 x 128 = 512 bytes) is re-sent every ~20 ms.
//
// Runs on the READ clock (37.037 MHz), the same clock as the checker, so the
// counters can be used directly (no clock-domain crossing needed).
//
// LUT OPTIMIZATIONS IN THIS FILE  (this block used most of the LUTs before)
//   1) ONE sequential binary->decimal converter instead of THREE combinational
//      ones. The old code had 3 copies of "double dabble" made of pure logic
//      (~35 add-3 cells each). Now one small converter does one bit per clock
//      (16 clocks per number), and converts only the number of the line being
//      drawn, while the 3 page-address commands are being sent (~200 clocks).
//      The FIFO fill level uses the same converter, so no extra tens/ones logic.
//   2) 5-bit character codes instead of 8-bit ASCII: codes 0..9 ARE the
//      digits, so a decimal digit needs no conversion at all. Fewer address
//      bits -> smaller text table and font table.
//   3) The 5x7 font table is a ROM with a clocked output. The attribute
//      rom_style = "block" asks Vivado to put it in one Block RAM (the ZedBoard
//      has 140 of them, the project used none) -> the font costs 0 LUTs.
//   4) The 20 ms pause between screens re-uses the 1 ms timer of the init
//      sequence (one 16-bit counter instead of a 1 ms AND a 20 ms counter).
// =============================================================================
`timescale 1ns/1ps

module oled_ctrl #(
    parameter MS_CYCLES = 37037             // clock cycles in 1 ms (37.037 MHz), < 65536
)(
    input  wire        clk,                 // read clock 37.037 MHz
    input  wire        rst_n,               // active-low reset
    // values to show
    input  wire [4:0]  fill,                // words inside the FIFO (0..16)
    input  wire        prot,                // protection ON (SW5)
    input  wire [15:0] fix_cnt,             // ECC-corrected words
    input  wire [15:0] retry_cnt,           // re-sent words (NAKs)
    input  wire [15:0] err_cnt,             // errors at the output
    input  wire        any_err,             // data_err | lost_err
    input  wire        pass,
    // Pmod OLED pins
    output reg         oled_cs,
    output reg         oled_sdin,
    output reg         oled_sclk,
    output reg         oled_dc,
    output reg         oled_res,
    output reg         oled_vbatc,
    output reg         oled_vddc
);

    // =========================================================================
    // 1) SPI byte sender: shifts out one byte, MSB first, SPI mode 0
    //    SCLK = clk / 8  (about 4.6 MHz, the SSD1306 allows up to 10 MHz)
    // =========================================================================
    reg        tx_start;                    // pulse: send tx_byte
    reg  [7:0] tx_byte;
    reg        tx_dc;                       // 0 = command, 1 = data
    reg        tx_busy;
    reg  [7:0] sh;                          // shift register
    reg  [3:0] nbit;                        // bits left to send
    reg  [1:0] div;                         // 4 clocks per half SCLK period

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_busy   <= 1'b0;
            oled_cs   <= 1'b1;
            oled_sclk <= 1'b0;
            oled_sdin <= 1'b0;
            oled_dc   <= 1'b0;
            sh <= 8'd0;  nbit <= 4'd0;  div <= 2'd0;
        end else if (!tx_busy) begin
            if (tx_start) begin             // start a byte
                tx_busy   <= 1'b1;
                oled_cs   <= 1'b0;
                oled_dc   <= tx_dc;
                oled_sdin <= tx_byte[7];    // first bit ready before 1st rising edge
                sh        <= {tx_byte[6:0], 1'b0};
                nbit      <= 4'd8;
                div       <= 2'd0;
                oled_sclk <= 1'b0;
            end
        end else begin
            div <= div + 2'd1;
            if (div == 2'd3) begin          // half period over
                if (!oled_sclk) begin
                    oled_sclk <= 1'b1;      // rising edge: OLED reads the bit
                end else begin
                    oled_sclk <= 1'b0;      // falling edge: next bit
                    nbit      <= nbit - 4'd1;
                    if (nbit == 4'd1) begin // that was the last bit
                        tx_busy <= 1'b0;
                        oled_cs <= 1'b1;
                    end else begin
                        oled_sdin <= sh[7];
                        sh        <= {sh[6:0], 1'b0};
                    end
                end
            end
        end
    end

    // =========================================================================
    // 2) Power-on / init "program": one step per entry
    //    op 0 = send command byte   op 1 = wait N ms
    //    op 2 = set pins: arg bit2 = VDD on, bit1 = VBAT on, bit0 = RES level
    //           (the VDDC / VBATC pins are active low: 'on' drives them to 0)
    //    op 3 = init finished
    // =========================================================================
    function [9:0] init_step;               // {op[1:0], arg[7:0]}
        input [4:0] i;
        case (i)
            5'd0 : init_step = {2'd2, 8'b0000_0101};  // VDD ON,  VBAT off, RES=1
            5'd1 : init_step = {2'd1, 8'd1};          // wait 1 ms
            5'd2 : init_step = {2'd0, 8'hAE};         // display OFF
            5'd3 : init_step = {2'd2, 8'b0000_0100};  // RES = 0 (reset the chip)
            5'd4 : init_step = {2'd1, 8'd1};          // wait 1 ms
            5'd5 : init_step = {2'd2, 8'b0000_0101};  // RES = 1
            5'd6 : init_step = {2'd1, 8'd1};          // wait 1 ms
            5'd7 : init_step = {2'd0, 8'h8D};         // charge pump ...
            5'd8 : init_step = {2'd0, 8'h14};         //   ... ON
            5'd9 : init_step = {2'd0, 8'hD9};         // pre-charge period ...
            5'd10: init_step = {2'd0, 8'hF1};         //   ... value
            5'd11: init_step = {2'd2, 8'b0000_0111};  // VBAT ON too (display power)
            5'd12: init_step = {2'd1, 8'd100};        // wait 100 ms
            5'd13: init_step = {2'd0, 8'h81};         // contrast ...
            5'd14: init_step = {2'd0, 8'h0F};         //   ... value
            5'd15: init_step = {2'd0, 8'hA1};         // columns right-to-left (upright text)
            5'd16: init_step = {2'd0, 8'hC8};         // rows bottom-to-top    (upright text)
            5'd17: init_step = {2'd0, 8'hDA};         // COM pin config ...
            5'd18: init_step = {2'd0, 8'h20};         //   ... value for 128x32
            5'd19: init_step = {2'd0, 8'hAF};         // display ON
            default: init_step = {2'd3, 8'h00};       // done
        endcase
    endfunction

    // =========================================================================
    // 3) Text on the screen
    // =========================================================================
    // ---- 5-bit character codes (codes 0..9 are the digits themselves) ----
    localparam [4:0] C_0 = 5'd0,  C_1 = 5'd1,  C_2 = 5'd2,  C_3 = 5'd3,  C_4 = 5'd4,
                     C_5 = 5'd5,  C_6 = 5'd6,  C_7 = 5'd7,  C_8 = 5'd8,  C_9 = 5'd9,
                     C_SP = 5'd10,                                   // space
                     C_A = 5'd11, C_C = 5'd12, C_D = 5'd13, C_E = 5'd14, C_F = 5'd15,
                     C_I = 5'd16, C_N = 5'd17, C_O = 5'd18, C_P = 5'd19, C_R = 5'd20,
                     C_S = 5'd21, C_T = 5'd22, C_U = 5'd23, C_X = 5'd24,
                     C_EXCL = 5'd25;                                 // '!'

    // ---- fixed text of the 4 lines (number / ON-OFF / status places come later) ----
    function [4:0] text_code;
        input [1:0] line;                   // 0..3
        input [3:0] pos;                    // 0..15
        begin
            text_code = C_SP;
            case (line)
                2'd0: case (pos)            // "FIFO .. O..  ...."
                    4'd0: text_code = C_F;   4'd1: text_code = C_I;
                    4'd2: text_code = C_F;   4'd3: text_code = C_O;
                    4'd8: text_code = C_O;
                    default: text_code = C_SP;
                endcase
                2'd1: case (pos)            // "ECC FIXED  ....."
                    4'd0: text_code = C_E;   4'd1: text_code = C_C;   4'd2: text_code = C_C;
                    4'd4: text_code = C_F;   4'd5: text_code = C_I;   4'd6: text_code = C_X;
                    4'd7: text_code = C_E;   4'd8: text_code = C_D;
                    default: text_code = C_SP;
                endcase
                2'd2: case (pos)            // "RETRIES    ....."
                    4'd0: text_code = C_R;   4'd1: text_code = C_E;   4'd2: text_code = C_T;
                    4'd3: text_code = C_R;   4'd4: text_code = C_I;   4'd5: text_code = C_E;
                    4'd6: text_code = C_S;
                    default: text_code = C_SP;
                endcase
                default: case (pos)         // "OUT ERRORS ....."
                    4'd0: text_code = C_O;   4'd1: text_code = C_U;   4'd2: text_code = C_T;
                    4'd4: text_code = C_E;   4'd5: text_code = C_R;   4'd6: text_code = C_R;
                    4'd7: text_code = C_O;   4'd8: text_code = C_R;   4'd9: text_code = C_S;
                    default: text_code = C_SP;
                endcase
            endcase
        end
    endfunction

    // ---- status word: RUN / PASS / ERR! ----
    function [4:0] stat_code;
        input [1:0] st;                     // 0 RUN, 1 PASS, 2 ERR!
        input [1:0] k;                      // letter 0..3 (positions 12..15)
        case ({st, k})
            4'b00_00: stat_code = C_R;  4'b00_01: stat_code = C_U;
            4'b00_10: stat_code = C_N;  4'b00_11: stat_code = C_SP;
            4'b01_00: stat_code = C_P;  4'b01_01: stat_code = C_A;
            4'b01_10: stat_code = C_S;  4'b01_11: stat_code = C_S;
            4'b10_00: stat_code = C_E;  4'b10_01: stat_code = C_R;
            4'b10_10: stat_code = C_R;  4'b10_11: stat_code = C_EXCL;
            default:  stat_code = C_SP;
        endcase
    endfunction

    // values frozen at the start of each screen refresh (no half-updated text)
    reg [4:0]  s_fill;
    reg [15:0] s_fix, s_retry, s_err;
    reg        s_on;                        // protection ON
    reg [1:0]  s_stat;                      // 0 RUN, 1 PASS, 2 ERR!

    reg [1:0] page;                         // which text line (0..3)
    reg [6:0] xcol;                         // which pixel column (0..127)
    wire [3:0] cpos = xcol[6:3];            // character position 0..15
    wire [2:0] gcol = xcol[2:0];            // column inside the character

    // =========================================================================
    // 3a) ONE sequential binary -> decimal converter ("double dabble")
    //     Started once per line; 16 clocks later 'bcd' holds 5 decimal digits
    //     of the number shown on that line (line 0: the FIFO fill level).
    //     Each clock: every digit > 4 gets +3, then {bcd, bin} shifts left by 1.
    // =========================================================================
    reg        conv_go;                     // pulse: start converting this line's number
    reg [15:0] bin;                         // binary bits still to shift in
    reg [19:0] bcd;                         // 5 digits: bcd[19:16] = ten-thousands ... bcd[3:0] = ones
    reg [4:0]  ccnt;                        // shifts left to do (16 .. 0)

    function [3:0] add3;                    // one double-dabble cell
        input [3:0] d;
        add3 = (d > 4'd4) ? d + 4'd3 : d;
    endfunction

    wire [19:0] bcd_adj = {add3(bcd[19:16]), add3(bcd[15:12]), add3(bcd[11:8]),
                           add3(bcd[7:4]),   add3(bcd[3:0])};

    reg [15:0] src;                         // the number of the current line
    always @(*) begin
        case (page)
            2'd0:    src = {11'd0, s_fill};
            2'd1:    src = s_fix;
            2'd2:    src = s_retry;
            default: src = s_err;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bin <= 16'd0;  bcd <= 20'd0;  ccnt <= 5'd0;
        end else if (conv_go) begin
            bin  <= src;
            bcd  <= 20'd0;
            ccnt <= 5'd16;
        end else if (ccnt != 5'd0) begin
            {bcd, bin} <= {bcd_adj, bin} << 1;
            ccnt       <= ccnt - 5'd1;
        end
    end

    // =========================================================================
    // 3b) Which character is at (page, cpos)?
    // =========================================================================
    reg [3:0] digit;                        // the decimal digit for this position
    always @(*) begin
        case (cpos)
            4'd11:       digit = bcd[19:16];
            4'd12:       digit = bcd[15:12];
            4'd13:       digit = bcd[11:8];
            4'd5, 4'd14: digit = bcd[7:4];  // line 0 pos 5 = tens of the fill level
            default:     digit = bcd[3:0];  // pos 6 / 15 = ones
        endcase
    end

    wire is_digit = (page == 2'd0) ? (cpos == 4'd5 || cpos == 4'd6) : (cpos >= 4'd11);
    wire is_stat  = (page == 2'd0) && (cpos >= 4'd12);
    wire is_onoff = (page == 2'd0) && (cpos == 4'd9 || cpos == 4'd10);   // "N " or "FF"
    wire [4:0] onoff = s_on ? ((cpos == 4'd9) ? C_N : C_SP) : C_F;

    wire [4:0] code = is_digit ? {1'b0, digit} :
                      is_stat  ? stat_code(s_stat, cpos[1:0]) :
                      is_onoff ? onoff :
                                 text_code(page, cpos);

    // =========================================================================
    // 3c) 5 x 7 FONT ROM  ->  one Block RAM (0 LUTs)
    //     address = {character code, column inside the character}
    //     data    = 8 pixels of that column, bit 0 = top pixel
    //     Columns 0, 6, 7 of every character are blank (spacing).
    //     The output is registered (needed for a Block RAM). That is fine:
    //     'code' changes at least 60 clocks before the byte is sent.
    // =========================================================================
    (* rom_style = "block" *) reg [7:0] pix;
    always @(posedge clk) begin
        case ({code, gcol})
            {C_0,3'd1}: pix <= 8'h3E; {C_0,3'd2}: pix <= 8'h51; {C_0,3'd3}: pix <= 8'h49; {C_0,3'd4}: pix <= 8'h45; {C_0,3'd5}: pix <= 8'h3E;
            {C_1,3'd2}: pix <= 8'h42; {C_1,3'd3}: pix <= 8'h7F; {C_1,3'd4}: pix <= 8'h40;
            {C_2,3'd1}: pix <= 8'h42; {C_2,3'd2}: pix <= 8'h61; {C_2,3'd3}: pix <= 8'h51; {C_2,3'd4}: pix <= 8'h49; {C_2,3'd5}: pix <= 8'h46;
            {C_3,3'd1}: pix <= 8'h21; {C_3,3'd2}: pix <= 8'h41; {C_3,3'd3}: pix <= 8'h45; {C_3,3'd4}: pix <= 8'h4B; {C_3,3'd5}: pix <= 8'h31;
            {C_4,3'd1}: pix <= 8'h18; {C_4,3'd2}: pix <= 8'h14; {C_4,3'd3}: pix <= 8'h12; {C_4,3'd4}: pix <= 8'h7F; {C_4,3'd5}: pix <= 8'h10;
            {C_5,3'd1}: pix <= 8'h27; {C_5,3'd2}: pix <= 8'h45; {C_5,3'd3}: pix <= 8'h45; {C_5,3'd4}: pix <= 8'h45; {C_5,3'd5}: pix <= 8'h39;
            {C_6,3'd1}: pix <= 8'h3C; {C_6,3'd2}: pix <= 8'h4A; {C_6,3'd3}: pix <= 8'h49; {C_6,3'd4}: pix <= 8'h49; {C_6,3'd5}: pix <= 8'h30;
            {C_7,3'd1}: pix <= 8'h01; {C_7,3'd2}: pix <= 8'h71; {C_7,3'd3}: pix <= 8'h09; {C_7,3'd4}: pix <= 8'h05; {C_7,3'd5}: pix <= 8'h03;
            {C_8,3'd1}: pix <= 8'h36; {C_8,3'd2}: pix <= 8'h49; {C_8,3'd3}: pix <= 8'h49; {C_8,3'd4}: pix <= 8'h49; {C_8,3'd5}: pix <= 8'h36;
            {C_9,3'd1}: pix <= 8'h06; {C_9,3'd2}: pix <= 8'h49; {C_9,3'd3}: pix <= 8'h49; {C_9,3'd4}: pix <= 8'h29; {C_9,3'd5}: pix <= 8'h1E;
            {C_A,3'd1}: pix <= 8'h7E; {C_A,3'd2}: pix <= 8'h11; {C_A,3'd3}: pix <= 8'h11; {C_A,3'd4}: pix <= 8'h11; {C_A,3'd5}: pix <= 8'h7E;
            {C_C,3'd1}: pix <= 8'h3E; {C_C,3'd2}: pix <= 8'h41; {C_C,3'd3}: pix <= 8'h41; {C_C,3'd4}: pix <= 8'h41; {C_C,3'd5}: pix <= 8'h22;
            {C_D,3'd1}: pix <= 8'h7F; {C_D,3'd2}: pix <= 8'h41; {C_D,3'd3}: pix <= 8'h41; {C_D,3'd4}: pix <= 8'h22; {C_D,3'd5}: pix <= 8'h1C;
            {C_E,3'd1}: pix <= 8'h7F; {C_E,3'd2}: pix <= 8'h49; {C_E,3'd3}: pix <= 8'h49; {C_E,3'd4}: pix <= 8'h49; {C_E,3'd5}: pix <= 8'h41;
            {C_F,3'd1}: pix <= 8'h7F; {C_F,3'd2}: pix <= 8'h09; {C_F,3'd3}: pix <= 8'h09; {C_F,3'd4}: pix <= 8'h09; {C_F,3'd5}: pix <= 8'h01;
            {C_I,3'd2}: pix <= 8'h41; {C_I,3'd3}: pix <= 8'h7F; {C_I,3'd4}: pix <= 8'h41;
            {C_N,3'd1}: pix <= 8'h7F; {C_N,3'd2}: pix <= 8'h04; {C_N,3'd3}: pix <= 8'h08; {C_N,3'd4}: pix <= 8'h10; {C_N,3'd5}: pix <= 8'h7F;
            {C_O,3'd1}: pix <= 8'h3E; {C_O,3'd2}: pix <= 8'h41; {C_O,3'd3}: pix <= 8'h41; {C_O,3'd4}: pix <= 8'h41; {C_O,3'd5}: pix <= 8'h3E;
            {C_P,3'd1}: pix <= 8'h7F; {C_P,3'd2}: pix <= 8'h09; {C_P,3'd3}: pix <= 8'h09; {C_P,3'd4}: pix <= 8'h09; {C_P,3'd5}: pix <= 8'h06;
            {C_R,3'd1}: pix <= 8'h7F; {C_R,3'd2}: pix <= 8'h09; {C_R,3'd3}: pix <= 8'h19; {C_R,3'd4}: pix <= 8'h29; {C_R,3'd5}: pix <= 8'h46;
            {C_S,3'd1}: pix <= 8'h46; {C_S,3'd2}: pix <= 8'h49; {C_S,3'd3}: pix <= 8'h49; {C_S,3'd4}: pix <= 8'h49; {C_S,3'd5}: pix <= 8'h31;
            {C_T,3'd1}: pix <= 8'h01; {C_T,3'd2}: pix <= 8'h01; {C_T,3'd3}: pix <= 8'h7F; {C_T,3'd4}: pix <= 8'h01; {C_T,3'd5}: pix <= 8'h01;
            {C_U,3'd1}: pix <= 8'h3F; {C_U,3'd2}: pix <= 8'h40; {C_U,3'd3}: pix <= 8'h40; {C_U,3'd4}: pix <= 8'h40; {C_U,3'd5}: pix <= 8'h3F;
            {C_X,3'd1}: pix <= 8'h63; {C_X,3'd2}: pix <= 8'h14; {C_X,3'd3}: pix <= 8'h08; {C_X,3'd4}: pix <= 8'h14; {C_X,3'd5}: pix <= 8'h63;
            {C_EXCL,3'd3}: pix <= 8'h5F;
            default: pix <= 8'h00;          // space, and the blank spacing columns
        endcase
    end

    // =========================================================================
    // 4) Main controller
    // =========================================================================
    localparam S_INIT  = 3'd0,  S_WAIT = 3'd1,  S_SEND = 3'd2,
               S_PAGE  = 3'd3,  S_DATA = 3'd4,  S_REST = 3'd5;

    reg [2:0]  st, st_after;                // state, and where to go after a byte / a wait
    reg [4:0]  istep;                       // init step number
    reg [15:0] mscnt;                       // counts clocks inside 1 ms
    reg [7:0]  msleft;                      // ms left to wait
    reg [1:0]  pcmd;                        // which of the 3 page commands
    wire [9:0] is = init_step(istep);

    // send one byte, then continue in state "nxt"
    task send;
        input [7:0] b;
        input       dc;
        input [2:0] nxt;
        begin
            tx_byte  <= b;
            tx_dc    <= dc;
            tx_start <= 1'b1;
            st       <= S_SEND;
            st_after <= nxt;
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_INIT;  st_after <= S_INIT;
            istep <= 5'd0;  mscnt <= 16'd0;  msleft <= 8'd0;
            page <= 2'd0;  xcol <= 7'd0;  pcmd <= 2'd0;
            tx_start <= 1'b0;  tx_byte <= 8'h00;  tx_dc <= 1'b0;
            conv_go <= 1'b0;
            oled_vddc <= 1'b1;  oled_vbatc <= 1'b1;  oled_res <= 1'b1;   // all OFF
            s_fill <= 5'd0;  s_fix <= 16'd0;  s_retry <= 16'd0;  s_err <= 16'd0;  s_on <= 1'b0;
            s_stat <= 2'd0;
        end else begin
            tx_start <= 1'b0;
            conv_go  <= 1'b0;
            case (st)
                // ---------------- run the init program ----------------
                S_INIT: begin
                    case (is[9:8])
                        2'd0: begin send(is[7:0], 1'b0, S_INIT); istep <= istep + 5'd1; end
                        2'd1: begin                       // wait N ms, then come back here
                                  msleft <= is[7:0];  mscnt <= 16'd0;
                                  st <= S_WAIT;  st_after <= S_INIT;
                                  istep <= istep + 5'd1;
                              end
                        2'd2: begin
                                  oled_vddc  <= ~is[2];   // bit2 = 1 -> VDD on  (pin low)
                                  oled_vbatc <= ~is[1];   // bit1 = 1 -> VBAT on (pin low)
                                  oled_res   <=  is[0];   // bit0 = RES pin level
                                  istep <= istep + 5'd1;
                              end
                        default: begin page <= 2'd0; pcmd <= 2'd0; st <= S_PAGE; end
                    endcase
                end

                // ---------------- wait msleft ms (shared by init and refresh) ----
                S_WAIT: begin
                    if (msleft == 8'd0)
                        st <= st_after;
                    else if (mscnt == MS_CYCLES - 1) begin
                        mscnt <= 16'd0;  msleft <= msleft - 8'd1;
                    end else
                        mscnt <= mscnt + 16'd1;
                end

                // ---------------- wait for a byte to finish ----------------
                S_SEND: if (!tx_start && !tx_busy) st <= st_after;

                // ---------------- page header: B0+page, 00, 10 ----------------
                S_PAGE: begin
                    if (page == 2'd0 && pcmd == 2'd0) begin      // new screen: freeze values
                        s_fill <= fill;  s_fix <= fix_cnt;  s_retry <= retry_cnt;
                        s_err  <= err_cnt;   s_on <= prot;
                        s_stat <= any_err ? 2'd2 : (pass ? 2'd1 : 2'd0);
                    end
                    if (pcmd == 2'd1) conv_go <= 1'b1;            // convert this line's number
                    case (pcmd)
                        2'd0: send(8'hB0 | {6'd0, page}, 1'b0, S_PAGE);  // page address
                        2'd1: send(8'h00, 1'b0, S_PAGE);                 // column low  = 0
                        default: send(8'h10, 1'b0, S_DATA);              // column high = 0
                    endcase
                    pcmd <= pcmd + 2'd1;
                    xcol <= 7'd0;
                end

                // ---------------- 128 pixel bytes of this page ----------------
                S_DATA: begin
                    send(pix, 1'b1, (xcol == 7'd127) ? S_REST : S_DATA);
                    xcol <= xcol + 7'd1;
                    if (xcol == 7'd127) begin
                        pcmd <= 2'd0;
                        page <= page + 2'd1;
                    end
                end

                // ---------------- after a page: next page, or rest 20 ms ----------------
                S_REST: begin
                    if (page != 2'd0) st <= S_PAGE;              // more pages
                    else begin                                    // screen done: pause 20 ms
                        msleft <= 8'd20;  mscnt <= 16'd0;
                        st <= S_WAIT;  st_after <= S_PAGE;
                    end
                end
                default: st <= S_INIT;
            endcase
        end
    end

endmodule
