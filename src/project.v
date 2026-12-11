/*
 * Hypnotic concentric rings effect
 * ui_in[0] = speed (0=slow, 1=fast)
 * ui_in[1] = direction (0=outward, 1=inward)
 * ui_in[2] = mode step: each press advances the mode, 0..7 then wraps to 0
 * 
 * Created by David "Polyblanc" Woodside on 2026-12-10 
 * Chip recieved for free, courtesy of VENSA
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_um_Polyblanc_MICROHOT (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

    // VGA signals from sync generator
    wire hsync, vsync, display_on;
    wire [9:0] hpos, vpos;

    // Instantiate the sync generator
    hvsync_generator hvsync_gen (
        .clk(clk),
        .reset(~rst_n),
        .hsync(hsync),
        .vsync(vsync),
        .display_on(display_on),
        .hpos(hpos),
        .vpos(vpos)
    );

    // Frame counter for animation
    reg [9:0] frame;

    // Control inputs
    wire speed     = ui_in[0];  // 0=slow, 1=fast
    wire direction = ui_in[1];  // 0=outward, 1=inward
    wire palShift  = ui_in[2];  // mode step button (rising edge)

    /*
    Mode (3-bit counter, 8 values, wraps 7 -> 0 on its own):
    0: vanilla
    1: absolute values use the OTHER axis's sign bit
    2: distance uses min + max/2 instead of max + min/2 (four-pointed stars)
    3: anim_offset = frame squared instead of frame doubled
    4: counter-flow: red rings flow one way, blue rings the other (moire).
       Each visit to mode 4 gets the next tint: neutral, red, deeper red, blue, then repeats.
    5: Munching Squares: shape = abs_x XOR abs_y instead of a distance
    6: ripple: the picture is pushed left/right by a triangle wave down the screen
    7: mosaic: pixels grouped into 8x8, 4x4, 2x2, 1x1 blocks, cycling over time
    */

    // ---- Mode select: synchronise, debounce, edge-detect, count ----
    wire frame_tick = (hpos == 0 && vpos == 0);   // once per frame, ~59.94 Hz
    reg       btn_s1, btn_s2, btn_prev;
    reg [2:0] mode;
    reg [1:0] tint;                               // steps each time mode 4 is left

    wire m1 = (mode == 3'd1);
    wire m2 = (mode == 3'd2);
    wire m3 = (mode == 3'd3);
    wire m4 = (mode == 3'd4);
    wire m5 = (mode == 3'd5);
    wire m6 = (mode == 3'd6);
    wire m7 = (mode == 3'd7);

    // Mode 7: mosaic. Clearing low bits of the position groups pixels into blocks.
    // frame[8:7] picks the block size, so it pixelates and sharpens on a loop.
    wire [9:0] mosaic_mask = (frame[8:7] == 2'd0) ? 10'h3F8 :   // 8x8
                             (frame[8:7] == 2'd1) ? 10'h3FC :   // 4x4
                             (frame[8:7] == 2'd2) ? 10'h3FE :   // 2x2
                                                    10'h3FF;    // sharp
    wire [9:0] px = m7 ? (hpos & mosaic_mask) : hpos;
    wire [9:0] py = m7 ? (vpos & mosaic_mask) : vpos;

    // Centered coordinates (signed)
    wire signed [10:0] cx0 = $signed({1'b0, px}) - 11'sd320;
    wire signed [10:0] cy  = $signed({1'b0, py}) - 11'sd240;

    // Mode 6: ripple. A triangle wave (0..31..0) down the screen, moving with frame,
    // shifts each line left or right by up to 16 pixels.
    wire [5:0] wave_t   = vpos[5:0] + frame[5:0];
    wire [4:0] wave_tri = wave_t[5] ? ~wave_t[4:0] : wave_t[4:0];
    wire signed [10:0] cx_wave = cx0 + $signed({6'b0, wave_tri}) - 11'sd16;
    wire signed [10:0] cx = m6 ? cx_wave : cx0;

    // Absolute values. Mode 1: each axis is negated using the other axis's sign.
    wire sign_x = m1 ? cy[10] : cx[10];
    wire sign_y = m1 ? cx[10] : cy[10];
    wire [9:0] abs_x = sign_x ? (~cx[9:0] + 1'b1) : cx[9:0];
    wire [9:0] abs_y = sign_y ? (~cy[9:0] + 1'b1) : cy[9:0];

    // Distance approximation. Mode 2: max and min swap roles.
    // One comparator feeds both, so hi/lo match the original max/min exactly.
    wire       x_bigger = (abs_x > abs_y);
    wire [9:0] hi = x_bigger ? abs_x : abs_y;
    wire [9:0] lo = x_bigger ? abs_y : abs_x;
    wire [9:0] max_d = m2 ? lo : hi;
    wire [9:0] min_d = m2 ? hi : lo;
    wire [9:0] dist_approx  = max_d + {1'b0, min_d[9:1]};

    // Mode 5: Munching Squares shape instead of a distance.
    wire [9:0] radius = m5 ? (abs_x ^ abs_y) : dist_approx;

    // Animated offset. Mode 3: frame squared. The 8-bit result keeps only the
    // low 8 bits of the product, so it wraps mod 256; no cap is needed.
    wire [7:0] off_double  = {frame[6:0], 1'b0};          // same as frame + frame
    wire [7:0] off_square  = frame[6:0] * frame[6:0];     // sized to 8 bits by the LHS
    wire [7:0] anim_offset = m3 ? off_square : off_double;
    wire [7:0] anim_radius  = direction ? (radius[7:0] - anim_offset) : (radius[7:0] + anim_offset);

    // Mode 4: a second ring set moving the opposite way.
    wire [7:0] anim_counter = direction ? (radius[7:0] + anim_offset) : (radius[7:0] - anim_offset);

    // Mode 4 tint: 0 neutral, 1 red floor, 2 brighter red floor, 3 blue floor.
    wire [1:0] tint_r = {tint == 2'd2, tint == 2'd1};
    wire [1:0] tint_b = {tint == 2'd3, 1'b0};

    // Final color outputs
    wire [1:0] r_sel = m4 ? (anim_radius[5:4]  | tint_r) : anim_radius[5:4];
    wire [1:0] g_sel = m4 ? 2'b00                         : anim_radius[6:5];
    wire [1:0] b_sel = m4 ? (anim_counter[5:4] | tint_b) : anim_radius[7:6];

    wire [1:0] r_out = r_sel & {2{display_on}};
    wire [1:0] g_out = g_sel & {2{display_on}};
    wire [1:0] b_out = b_sel & {2{display_on}};

    // VGA output mapping (RGB222 on Tiny VGA PMOD)
    assign uo_out[0] = r_out[1];  // R1
    assign uo_out[4] = r_out[0];  // R0
    assign uo_out[1] = g_out[1];  // G1
    assign uo_out[5] = g_out[0];  // G0
    assign uo_out[2] = b_out[1];  // B1
    assign uo_out[6] = b_out[0];  // B0
    assign uo_out[3] = vsync;     // VSYNC
    assign uo_out[7] = hsync;     // HSYNC

    // Bidirectional pins unused
    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;

    // Frame counter + mode counter + tint
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frame    <= 0;
            btn_s1   <= 1'b0;
            btn_s2   <= 1'b0;
            btn_prev <= 1'b0;
            mode     <= 3'd0;
            tint     <= 2'd0;
        end else begin
            btn_s1 <= palShift;          // 2-FF synchroniser
            btn_s2 <= btn_s1;
            if (frame_tick) begin
                frame    <= frame + (speed ? 10'd2 : 10'd1);
                btn_prev <= btn_s2;      // sample once per frame = debounce
                if (btn_s2 & ~btn_prev) begin   // rising edge
                    mode <= mode + 3'd1;
                    if (mode == 3'd4)           // leaving mode 4: next visit gets the next tint
                        tint <= tint + 2'd1;
                end
            end
        end
    end

    // Unused signals
    wire _unused = &{ena, uio_in, ui_in[7:3], radius[9:8], frame[9], min_d[0],
                     anim_radius[3:0], anim_radius[7], anim_counter[7:6], anim_counter[3:0], 1'b0};

endmodule