// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Jerrys serieller Tonausgang: Takt, Wortwechsel, Unterbrechung (TRM S. 90 bis 92). Empfang nur mit fremdem Takt (CD).
module jton(
    input             clk, reset,
    input             w_e,
    input       [2:0] w_a,                        // Register $F1A140 + 4 * w_a
    input      [15:0] w_d,
    // CD-Laufwerk gibt den Takt (SMODE Bit 0 = 0): x_e meldet ein Paar, Links im unteren Wort (ANNAHME, folgt aus der Lage der Daten im Abbild)
    input             x_e,
    input      [31:0] x_d,
    output reg [15:0] rl, rr,                     // empfangen, $F1A148 und $F1A14C
    output     [15:0] sstat,
    output            irq,
    output reg [15:0] dl, dr,                     // Werte aus $F1A14C und $F1A148, wie sie auf die Leitung gehen
    output reg        neu                         // ein Paar ist fertig
);
    reg  [15:0] tl, tr;                           // $F1A148 (TRM: links), $F1A14C (rechts)
    reg   [7:0] sclk, c;
    reg   [5:0] mode;
    reg   [4:0] hb;                               // halbe Takte der Leitung im Wort
    reg         ws, h32, fr;                      // fr: fremder Takt laeuft
    reg   [7:0] xc;
    reg  [15:0] xr;
    wire        xu = x_e & ~mode[0], xn = xc == 8'd1 & ~mode[0];     // Wortsignal steigt mit dem Paar, faellt 151 Takte spaeter (ANNAHME)
    // Takt der Leitung: Systemtakt / (2 (N + 1)); alle 16 Takte wechselt das Wort. SMODE schreiben beginnt neu (Buch 14.2, em S41)
    wire        half = mode[0] & c == 8'd0;
    wire        word = half & hb == 5'd31;
    wire        up   = word & ~ws & mode[2], dn = word & ws;
    assign irq   = xu & (mode[3] | mode[5]) | xn & (mode[4] | mode[5]) | up & mode[3] | dn & mode[4] | word & mode[5] & (~mode[1] | h32);
    assign sstat = {14'd0, {2{ws | ~mode[0] & ~fr}}};   // im Stillstand 3 (jirq.s); Bit 1 im Lauf: ANNAHME
    always @(posedge clk) begin
        neu <= 0;
        if (mode[0]) c <= half ? sclk : c - 8'd1;
        if (xc != 8'd0) xc <= xc - 8'd1;
        if (xu) begin ws <= 1; fr <= 1; xc <= 8'd151; rl <= x_d[15:0]; xr <= x_d[31:16]; dr <= tr; end
        if (xn) begin ws <= 0; rr <= xr; dl <= tl; neu <= 1; end
        if (half) hb <= hb + 5'd1;
        if (word) begin
            h32 <= ~h32;
            if (up | dn) ws <= ~ws;
            if (up) dr <= tr;
            if (dn) begin dl <= tl; neu <= 1; end
        end
        if (w_e) case (w_a)
            3'd2: tl <= w_d;
            3'd3: tr <= w_d;
            3'd4: sclk <= w_d[7:0];
            3'd5: begin mode <= w_d[5:0]; c <= sclk; hb <= 0; ws <= 0; h32 <= 0; fr <= 0; xc <= 0; end
            default: ;
        endcase
        if (reset) begin mode <= 0; sclk <= 0; c <= 0; hb <= 0; ws <= 0; h32 <= 0; tl <= 0; tr <= 0; dl <= 0; dr <= 0; fr <= 0; xc <= 0; rl <= 0; rr <= 0; end
    end
endmodule
