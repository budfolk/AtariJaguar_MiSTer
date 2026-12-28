// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Leistungsanzeige im Bild: neue Bilder je Sekunde und wie viel Prozent der Zeit Tom, Blitter und Objektprozessor arbeiten.
// Sie liegt hinter dem Jaguar, am Bildausgang, und aendert an ihm nichts. Einzuschalten im Menue.
module anzeige(
    input             clk, an, ein,
    input             neub,                       // neues Bild
    input             tom_an, blt_an, obj_an,
    input             ce, hblank, vblank,
    input       [7:0] ri, gi, bi,
    output      [7:0] r, g, b
);
    // Zaehlen ohne Teilen: je Sekunde (26590906 Takte) sind 265909 Takte ein Prozent
    reg  [24:0] s;
    reg  [18:0] pt, pb, po;
    reg  [11:0] zf, zt, zb, zo, fps, tom, blt, obj;       // dezimal, drei Stellen
    wire        ende = s == 25'd26590905;
    function [11:0] plus(input [11:0] x);
        plus = x[3:0] != 4'd9 ? x + 12'd1 : x[7:4] != 4'd9 ? {x[11:8], x[7:4] + 4'd1, 4'd0} : {x[11:8] + 4'd1, 8'd0};
    endfunction
    function [4:0] h(input [11:0] x); h = x[11:8] == 4'd0 ? 5'd10 : {1'b0, x[11:8]}; endfunction
    function [4:0] t(input [11:0] x); t = x[11:4] == 8'd0 ? 5'd10 : {1'b0, x[7:4]}; endfunction
    function [4:0] e(input [11:0] x); e = {1'b0, x[3:0]}; endfunction
    always @(posedge clk) begin
        s <= ende ? 25'd0 : s + 25'd1;
        if (neub) zf <= plus(zf);
        if (tom_an) begin if (pt == 19'd265908) begin pt <= 0; zt <= plus(zt); end else pt <= pt + 19'd1; end
        if (blt_an) begin if (pb == 19'd265908) begin pb <= 0; zb <= plus(zb); end else pb <= pb + 19'd1; end
        if (obj_an) begin if (po == 19'd265908) begin po <= 0; zo <= plus(zo); end else po <= po + 19'd1; end
        if (ende | ~an) begin zf <= 0; zt <= 0; zb <= 0; zo <= 0; pt <= 0; pb <= 0; po <= 0; end
        if (ende) begin fps <= zf; tom <= zt; blt <= zb; obj <= zo; end
        if (~an) begin s <= 0; fps <= 0; tom <= 0; blt <= 0; obj <= 0; end
    end
    // Ort im Bild: ein Punkt der Schrift ist 8 Takte breit und eine Zeile hoch, unabhaengig von der Punktbreite des Spiels
    reg  [10:0] x;
    reg   [7:0] y;
    reg         hb;
    always @(posedge clk) begin
        hb <= hblank;
        x <= hblank ? 11'd0 : &x ? x : x + 11'd1;
        if (vblank) y <= 0; else if (hblank & ~hb & ~&y) y <= y + 8'd1;
    end
    wire [10:0] xx = x - 11'd112;
    wire  [7:0] yy = y - 8'd10;
    wire  [4:0] nr = xx[9:5];
    reg   [4:0] c;
    always @* case (nr)
            5'd0: c = 5'd11;
            5'd1: c = 5'd12;
            5'd2: c = 5'd13;
            5'd3: c = 5'd10;
            5'd4: c = h(fps);
            5'd5: c = t(fps);
            5'd6: c = e(fps);
            5'd7: c = 5'd10;
            5'd8: c = 5'd14;
            5'd9: c = 5'd15;
            5'd10: c = 5'd16;
            5'd11: c = 5'd10;
            5'd12: c = h(tom);
            5'd13: c = t(tom);
            5'd14: c = e(tom);
            5'd15: c = 5'd10;
            5'd16: c = 5'd17;
            5'd17: c = 5'd18;
            5'd18: c = 5'd14;
            5'd19: c = 5'd10;
            5'd20: c = h(blt);
            5'd21: c = t(blt);
            5'd22: c = e(blt);
            5'd23: c = 5'd10;
            5'd24: c = 5'd15;
            5'd25: c = 5'd17;
            5'd26: c = 5'd19;
            5'd27: c = 5'd10;
            5'd28: c = h(obj);
            5'd29: c = t(obj);
            5'd30: c = e(obj);
            default: c = 5'd10;
    endcase
    reg  [14:0] b5;
    always @* begin
        case (c1)
            5'd0: b5 = 15'b111101101101111;
            5'd1: b5 = 15'b010110010010111;
            5'd2: b5 = 15'b111001111100111;
            5'd3: b5 = 15'b111001111001111;
            5'd4: b5 = 15'b101101111001001;
            5'd5: b5 = 15'b111100111001111;
            5'd6: b5 = 15'b111100111101111;
            5'd7: b5 = 15'b111001001001001;
            5'd8: b5 = 15'b111101111101111;
            5'd9: b5 = 15'b111101111001111;
            5'd10: b5 = 15'b000000000000000;
            5'd11: b5 = 15'b111100110100100;
            5'd12: b5 = 15'b111101111100100;
            5'd13: b5 = 15'b111100111001111;
            5'd14: b5 = 15'b111010010010010;
            5'd15: b5 = 15'b111101101101111;
            5'd16: b5 = 15'b101111111101101;
            5'd17: b5 = 15'b110101110101110;
            5'd18: b5 = 15'b100100100100111;
            5'd19: b5 = 15'b001001001101111;
            default: b5 = 15'd0;
        endcase
    end
    reg   [4:0] c1;
    reg   [1:0] x1, x2;
    reg   [2:0] y1;
    reg         f1, f2, q1, q2, p;
    wire        feld = ein & xx < 11'd992 & yy < 8'd12;                 // schwarzer Grund
    wire        inn  = yy >= 8'd1 & yy < 8'd11;
    wire  [7:0] yz = yy - 8'd1;
    reg  [14:0] m1;
    always @(posedge clk) begin
        c1 <= c; x1 <= xx[4:3]; y1 <= yz[3:1]; f1 <= feld; q1 <= inn;
        m1 <= b5 << ({2'd0, y1} + {1'b0, y1, 1'b0}); x2 <= x1; f2 <= f1; q2 <= q1;
        p <= q2 & (x2 == 2'd0 ? m1[14] : x2 == 2'd1 ? m1[13] : x2 == 2'd2 & m1[12]); f3 <= f2;
    end
    reg f3;
    assign r = ~f3 ? ri : p ? 8'hFF : 8'd0;
    assign g = ~f3 ? gi : p ? 8'hE0 : 8'd0;
    assign b = ~f3 ? bi : p ? 8'h40 : 8'd0;
endmodule
