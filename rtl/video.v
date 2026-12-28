// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Zeilen- und Bildzaehler, Anzeige des Zeilenpuffers, Farbwandlung. Quellen: docs/ORIGIN.md.
module video #(parameter [9:0] VIH = 10'd610)(
    input             clk, reset,
    // Register, geschrieben in Worten ($F00028 bis $F00058)
    input             w_e,
    input       [6:1] w_a,
    input      [15:0] w_d,
    output reg [10:0] vc,
    output     [10:0] hc,
    output            start,                      // neue Zeile fuer den Objektprozessor, Puffer tauschen
    output reg        irq_v,
    output reg        sel,
    output            v_on,                       // Puffer wird gerade gezeigt
    output     [15:0] bgc,
    output      [8:0] v_a,
    input      [31:0] v_q,
    output reg        c_e0, c_e1,
    output reg  [8:0] c_a,
    // Bild
    output reg        ce_all,                     // Punkttakt auch im Rand und in der Austastung (fuer den Bildausgang)
    output reg        ce_pix, de, hblank, vblank, hs, vs,
    output reg  [7:0] r, g, b
);
    reg [15:0] vmode, bord1, bord2, bg;
    reg [10:0] hp, hbb, hbe, hsb, vp, vbb, vbe, vsb, hdb1, hdb2, hde, vdb, vde, vi;
    assign bgc = bg;
    always @(posedge clk) begin
        if (w_e) case ({w_a, 1'b0})
            7'h28: vmode <= w_d;      7'h2A: bord1 <= w_d;      7'h2C: bord2 <= w_d;      7'h2E: hp <= w_d[10:0];
            7'h30: hbb <= w_d[10:0];  7'h32: hbe <= w_d[10:0];  7'h34: hsb <= w_d[10:0];
            7'h38: hdb1 <= w_d[10:0]; 7'h3A: hdb2 <= w_d[10:0]; 7'h3C: hde <= w_d[10:0];
            7'h3E: vp <= w_d[10:0];   7'h40: vbb <= w_d[10:0];  7'h42: vbe <= w_d[10:0];  7'h44: vsb <= w_d[10:0];
            7'h46: vdb <= w_d[10:0];  7'h48: vde <= w_d[10:0];  7'h4E: vi <= w_d[10:0];
            7'h58: bg <= w_d;
            default: ;
        endcase
        if (reset) vmode <= 0;
    end
    wire       en = vmode[0];                     // ohne VIDEN steht alles (Buch 14.5)
    reg  [9:0] h;                                 // Takt in der Halbzeile
    reg        hh;                                // zweite Halbzeile
    assign hc = {hh, h};
    // VDB schaltet den Objektprozessor ein, VDE aus, nur bei genauer Gleichheit (gemessen, vdb.s). Bei VDE = $FFFF laeuft er also
    // auch oberhalb von VDB, und das Bild ist dort zu sehen (hoerbild.s am Jaguar, erster Strich 056 bei VDB 64)
    reg  vakt;
    wire vact = vc == vdb | vakt & vc != vde;
    assign start = en & vact & (hc == hdb1 | hc == hdb2);
    always @(posedge clk) begin
        irq_v <= 0;
        if (en) begin
            if (h == hp[9:0]) begin
                h <= 0; hh <= ~hh;
                if (vc == vp) begin vc <= 0; hh <= 0; end else vc <= vc + 11'd1;
            end else h <= h + 10'd1;
            irq_v <= h == VIH & vc == vi & vi[0];         // spaet in der Halbzeile, nur bei ungeradem VI (gemessen)
        end
        vakt <= vact;
        if (start) sel <= ~sel;
        if (reset) begin h <= 0; hh <= 0; vc <= 0; sel <= 0; vakt <= 0; end
    end

    // Punkt n beginnt n * (PWIDTH + 1) Takte nach HDB; lesen, im Takt danach mit BG loeschen
    reg        on, on1, on2, pc1, pc2, od1, pa1, pa2, pa3;
    reg  [2:0] pw;
    reg  [9:0] px;
    wire       m24 = vmode[2:1] == 2'd1;
    assign v_on = on;
    assign v_a = m24 ? px[8:0] : px[9:1];
    always @(posedge clk) begin
        if (start) begin on <= 1; pw <= 0; px <= 0; end
        else begin
            if (on & hc == hde) on <= 0;
            if (pw == vmode[11:9]) begin pw <= 0; if (on) px <= px + 10'd1; end else pw <= pw + 3'd1;
        end
        c_a <= v_a;
        c_e0 <= on & pw == 3'd0 & vmode[7] & (m24 | ~px[0]) & px < 10'd720 & ~start;
        c_e1 <= on & pw == 3'd0 & vmode[7] & (m24 | px[0]) & px < 10'd720 & ~start;
        on1 <= on; pc1 <= on & pw == 3'd0; od1 <= px[0];
        if (reset) on <= 0;
    end

    // Punkttakt am Ausgang: je Bild fest, so schnell wie die schmalsten Punkte des vorigen Bildes. Spiele wechseln PWIDTH mitten im Bild
    // (Doom: oben 8, unten 4 Takte); ein Bildausgang braucht aber gleich viele Punkte in jeder Zeile
    reg  [2:0] aw, am, ac;                        // gueltige Breite, schmalste bisher, Zaehler
    reg        vba;
    always @(posedge clk) begin
        ac <= start | ac >= aw ? 3'd0 : ac + 3'd1;
        vba <= vblank;
        if (vblank & ~vba) begin aw <= am; am <= vmode[11:9]; end
        else if (on & ~vblank & vmode[11:9] < am) am <= vmode[11:9];
        if (reset) begin aw <= 3'd3; am <= 3'd7; ac <= 0; end
    end

    // Farbe
    reg [31:0] w, w1;
    reg        on3, pc3;
    wire [15:0] p = od1 ? v_q[15:0] : v_q[31:16];
    always @(posedge clk) begin
        if (pc1) w <= m24 ? v_q : {16'd0, p};
        on2 <= on1; pc2 <= pc1; w1 <= w; on3 <= on2; pc3 <= pc2;
    end
    wire [7:0] cr, cg, cb;
    cry farbe(.clk(clk), .c(w[15:0]), .r(cr), .g(cg), .b(cb));
    wire rgb16 = vmode[2:1] == 2'd3 | vmode[2:1] == 2'd0 & vmode[8] & w1[0];   // VARMOD: Bit 0 waehlt je Punkt
    reg [3:0] hbd, hsd;
    always @(posedge clk) begin
        pa1 <= ac == 3'd0; pa2 <= pa1; pa3 <= pa2; ce_all <= pa3;
        ce_pix <= pc3;
        de <= on3;
        if (~on3)       {r, g, b} <= {bord1[7:0], bord1[15:8], bord2[7:0]};
        else if (m24)   {r, g, b} <= {w1[23:16], w1[31:24], w1[7:0]};
        else if (rgb16) {r, g, b} <= {w1[15:11], w1[15:13], w1[5:0], w1[5:4], w1[10:6], w1[10:8]};
        else            {r, g, b} <= {cr, cg, cb};
        hbd <= {hbd[2:0], hc >= hbb | hc < hbe}; hsd <= {hsd[2:0], hc >= hsb};
        hblank <= hbd[3]; hs <= hsd[3];
        vblank <= vc >= vbb | vc < vbe; vs <= vc >= vsb;
    end
endmodule

// CRY nach RGB: Farbe (Bits 15..8) waehlt je Grundfarbe einen Faktor (Tabelle im TRM, Seite 28), mal Helligkeit.
// Rundung: ANNAHME. Ergebnis einen Takt nach c.
module cry(input clk, input [15:0] c, output [7:0] r, g, b);
    reg [23:0] q;
    reg  [7:0] y;
    function [7:0] mal(input [7:0] f, input [7:0] h);
        reg [15:0] p;
        begin p = {8'd0, f} * {8'd0, h} + {8'd0, f}; mal = p[15:8]; end
    endfunction
    assign r = mal(q[23:16], y);
    assign g = mal(q[15:8], y);
    assign b = mal(q[7:0], y);
    always @(posedge clk) begin
        y <= c[7:0];
        case (c[15:8])
            8'h00: q <= 24'h0000FF;
            8'h01: q <= 24'h0011FF;
            8'h02: q <= 24'h0022FF;
            8'h03: q <= 24'h0033FF;
            8'h04: q <= 24'h0044FF;
            8'h05: q <= 24'h0055FF;
            8'h06: q <= 24'h0066FF;
            8'h07: q <= 24'h0077FF;
            8'h08: q <= 24'h0088FF;
            8'h09: q <= 24'h0099FF;
            8'h0A: q <= 24'h00AAFF;
            8'h0B: q <= 24'h00BBFF;
            8'h0C: q <= 24'h00CCFF;
            8'h0D: q <= 24'h00DDFF;
            8'h0E: q <= 24'h00EEFF;
            8'h0F: q <= 24'h00FFFF;
            8'h10: q <= 24'h2200FF;
            8'h11: q <= 24'h2213FF;
            8'h12: q <= 24'h2226FF;
            8'h13: q <= 24'h2239FF;
            8'h14: q <= 24'h224DFF;
            8'h15: q <= 24'h2260FF;
            8'h16: q <= 24'h2273FF;
            8'h17: q <= 24'h2286FF;
            8'h18: q <= 24'h229AFF;
            8'h19: q <= 24'h22ADFF;
            8'h1A: q <= 24'h22C0FF;
            8'h1B: q <= 24'h22D3FF;
            8'h1C: q <= 24'h22E7FF;
            8'h1D: q <= 24'h22FAFF;
            8'h1E: q <= 24'h13FFF0;
            8'h1F: q <= 24'h00FFDD;
            8'h20: q <= 24'h4400FF;
            8'h21: q <= 24'h4415FF;
            8'h22: q <= 24'h442BFF;
            8'h23: q <= 24'h4440FF;
            8'h24: q <= 24'h4456FF;
            8'h25: q <= 24'h446BFF;
            8'h26: q <= 24'h4481FF;
            8'h27: q <= 24'h4496FF;
            8'h28: q <= 24'h44ACFF;
            8'h29: q <= 24'h44C1FF;
            8'h2A: q <= 24'h44D7FF;
            8'h2B: q <= 24'h44ECFF;
            8'h2C: q <= 24'h40FFFC;
            8'h2D: q <= 24'h2BFFE6;
            8'h2E: q <= 24'h15FFD0;
            8'h2F: q <= 24'h00FFBB;
            8'h30: q <= 24'h6600FF;
            8'h31: q <= 24'h6617FF;
            8'h32: q <= 24'h662FFF;
            8'h33: q <= 24'h6647FF;
            8'h34: q <= 24'h665FFF;
            8'h35: q <= 24'h6677FF;
            8'h36: q <= 24'h668EFF;
            8'h37: q <= 24'h66A6FF;
            8'h38: q <= 24'h66BEFF;
            8'h39: q <= 24'h66D6FF;
            8'h3A: q <= 24'h66EEFF;
            8'h3B: q <= 24'h5FFFF8;
            8'h3C: q <= 24'h47FFE0;
            8'h3D: q <= 24'h2FFFC8;
            8'h3E: q <= 24'h17FFB1;
            8'h3F: q <= 24'h00FF99;
            8'h40: q <= 24'h8700FF;
            8'h41: q <= 24'h871AFF;
            8'h42: q <= 24'h8734FF;
            8'h43: q <= 24'h874EFF;
            8'h44: q <= 24'h8768FF;
            8'h45: q <= 24'h8782FF;
            8'h46: q <= 24'h879CFF;
            8'h47: q <= 24'h87B6FF;
            8'h48: q <= 24'h87D0FF;
            8'h49: q <= 24'h87EAFF;
            8'h4A: q <= 24'h82FFF9;
            8'h4B: q <= 24'h68FFDF;
            8'h4C: q <= 24'h4EFFC5;
            8'h4D: q <= 24'h34FFAB;
            8'h4E: q <= 24'h1AFF91;
            8'h4F: q <= 24'h00FF77;
            8'h50: q <= 24'hA900FF;
            8'h51: q <= 24'hA91CFF;
            8'h52: q <= 24'hA938FF;
            8'h53: q <= 24'hA955FF;
            8'h54: q <= 24'hA971FF;
            8'h55: q <= 24'hA98DFF;
            8'h56: q <= 24'hA9AAFF;
            8'h57: q <= 24'hA9C6FF;
            8'h58: q <= 24'hA9E2FF;
            8'h59: q <= 24'hAAFFFF;
            8'h5A: q <= 24'h8DFFE3;
            8'h5B: q <= 24'h71FFC6;
            8'h5C: q <= 24'h55FFAA;
            8'h5D: q <= 24'h38FF8D;
            8'h5E: q <= 24'h1CFF71;
            8'h5F: q <= 24'h00FF55;
            8'h60: q <= 24'hCB00FF;
            8'h61: q <= 24'hCB1EFF;
            8'h62: q <= 24'hCB3DFF;
            8'h63: q <= 24'hCB5BFF;
            8'h64: q <= 24'hCB7AFF;
            8'h65: q <= 24'hCB99FF;
            8'h66: q <= 24'hCBB7FF;
            8'h67: q <= 24'hCBD6FF;
            8'h68: q <= 24'hCBF4FF;
            8'h69: q <= 24'hB7FFEB;
            8'h6A: q <= 24'h99FFCC;
            8'h6B: q <= 24'h7AFFAD;
            8'h6C: q <= 24'h5BFF8F;
            8'h6D: q <= 24'h3DFF70;
            8'h6E: q <= 24'h1EFF51;
            8'h6F: q <= 24'h00FF33;
            8'h70: q <= 24'hED00FF;
            8'h71: q <= 24'hED20FF;
            8'h72: q <= 24'hED41FF;
            8'h73: q <= 24'hED62FF;
            8'h74: q <= 24'hED83FF;
            8'h75: q <= 24'hEDA4FF;
            8'h76: q <= 24'hEDC5FF;
            8'h77: q <= 24'hEDE6FF;
            8'h78: q <= 24'hE6FFF7;
            8'h79: q <= 24'hC5FFD6;
            8'h7A: q <= 24'hA4FFB5;
            8'h7B: q <= 24'h83FF94;
            8'h7C: q <= 24'h62FF73;
            8'h7D: q <= 24'h41FF52;
            8'h7E: q <= 24'h20FF31;
            8'h7F: q <= 24'h00FF11;
            8'h80: q <= 24'hFF00ED;
            8'h81: q <= 24'hFF20ED;
            8'h82: q <= 24'hFF41ED;
            8'h83: q <= 24'hFF62ED;
            8'h84: q <= 24'hFF83ED;
            8'h85: q <= 24'hFFA4ED;
            8'h86: q <= 24'hFFC5ED;
            8'h87: q <= 24'hFFE6ED;
            8'h88: q <= 24'hF7FFE6;
            8'h89: q <= 24'hD6FFC5;
            8'h8A: q <= 24'hB5FFA4;
            8'h8B: q <= 24'h94FF83;
            8'h8C: q <= 24'h73FF62;
            8'h8D: q <= 24'h52FF41;
            8'h8E: q <= 24'h31FF20;
            8'h8F: q <= 24'h11FF00;
            8'h90: q <= 24'hFF00CB;
            8'h91: q <= 24'hFF1ECB;
            8'h92: q <= 24'hFF3DCB;
            8'h93: q <= 24'hFF5BCB;
            8'h94: q <= 24'hFF7ACB;
            8'h95: q <= 24'hFF99CB;
            8'h96: q <= 24'hFFB7CB;
            8'h97: q <= 24'hFFD6CB;
            8'h98: q <= 24'hFFF4CB;
            8'h99: q <= 24'hEBFFB7;
            8'h9A: q <= 24'hCCFF99;
            8'h9B: q <= 24'hADFF7A;
            8'h9C: q <= 24'h8FFF5B;
            8'h9D: q <= 24'h70FF3D;
            8'h9E: q <= 24'h51FF1E;
            8'h9F: q <= 24'h33FF00;
            8'hA0: q <= 24'hFF00A9;
            8'hA1: q <= 24'hFF1CA9;
            8'hA2: q <= 24'hFF38A9;
            8'hA3: q <= 24'hFF55A9;
            8'hA4: q <= 24'hFF71A9;
            8'hA5: q <= 24'hFF8DA9;
            8'hA6: q <= 24'hFFAAA9;
            8'hA7: q <= 24'hFFC6A9;
            8'hA8: q <= 24'hFFE2A9;
            8'hA9: q <= 24'hFFFFAA;
            8'hAA: q <= 24'hE3FF8D;
            8'hAB: q <= 24'hC6FF71;
            8'hAC: q <= 24'hAAFF55;
            8'hAD: q <= 24'h8DFF38;
            8'hAE: q <= 24'h71FF1C;
            8'hAF: q <= 24'h55FF00;
            8'hB0: q <= 24'hFF0087;
            8'hB1: q <= 24'hFF1A87;
            8'hB2: q <= 24'hFF3487;
            8'hB3: q <= 24'hFF4E87;
            8'hB4: q <= 24'hFF6887;
            8'hB5: q <= 24'hFF8287;
            8'hB6: q <= 24'hFF9C87;
            8'hB7: q <= 24'hFFB687;
            8'hB8: q <= 24'hFFD087;
            8'hB9: q <= 24'hFFEA87;
            8'hBA: q <= 24'hF9FF82;
            8'hBB: q <= 24'hDFFF68;
            8'hBC: q <= 24'hC5FF4E;
            8'hBD: q <= 24'hABFF34;
            8'hBE: q <= 24'h91FF1A;
            8'hBF: q <= 24'h77FF00;
            8'hC0: q <= 24'hFF0066;
            8'hC1: q <= 24'hFF1766;
            8'hC2: q <= 24'hFF2F66;
            8'hC3: q <= 24'hFF4766;
            8'hC4: q <= 24'hFF5F66;
            8'hC5: q <= 24'hFF7766;
            8'hC6: q <= 24'hFF8E66;
            8'hC7: q <= 24'hFFA666;
            8'hC8: q <= 24'hFFBE66;
            8'hC9: q <= 24'hFFD666;
            8'hCA: q <= 24'hFFEE66;
            8'hCB: q <= 24'hF8FF5F;
            8'hCC: q <= 24'hE0FF47;
            8'hCD: q <= 24'hC8FF2F;
            8'hCE: q <= 24'hB1FF17;
            8'hCF: q <= 24'h99FF00;
            8'hD0: q <= 24'hFF0044;
            8'hD1: q <= 24'hFF1544;
            8'hD2: q <= 24'hFF2B44;
            8'hD3: q <= 24'hFF4044;
            8'hD4: q <= 24'hFF5644;
            8'hD5: q <= 24'hFF6B44;
            8'hD6: q <= 24'hFF8144;
            8'hD7: q <= 24'hFF9644;
            8'hD8: q <= 24'hFFAC44;
            8'hD9: q <= 24'hFFC144;
            8'hDA: q <= 24'hFFD744;
            8'hDB: q <= 24'hFFEC44;
            8'hDC: q <= 24'hFCFF40;
            8'hDD: q <= 24'hE6FF2B;
            8'hDE: q <= 24'hD0FF15;
            8'hDF: q <= 24'hBBFF00;
            8'hE0: q <= 24'hFF0022;
            8'hE1: q <= 24'hFF1322;
            8'hE2: q <= 24'hFF2622;
            8'hE3: q <= 24'hFF3922;
            8'hE4: q <= 24'hFF4D22;
            8'hE5: q <= 24'hFF6022;
            8'hE6: q <= 24'hFF7322;
            8'hE7: q <= 24'hFF8622;
            8'hE8: q <= 24'hFF9A22;
            8'hE9: q <= 24'hFFAD22;
            8'hEA: q <= 24'hFFC022;
            8'hEB: q <= 24'hFFD322;
            8'hEC: q <= 24'hFFE722;
            8'hED: q <= 24'hFFFA22;
            8'hEE: q <= 24'hF0FF13;
            8'hEF: q <= 24'hDDFF00;
            8'hF0: q <= 24'hFF0000;
            8'hF1: q <= 24'hFF1100;
            8'hF2: q <= 24'hFF2200;
            8'hF3: q <= 24'hFF3300;
            8'hF4: q <= 24'hFF4400;
            8'hF5: q <= 24'hFF5500;
            8'hF6: q <= 24'hFF6600;
            8'hF7: q <= 24'hFF7700;
            8'hF8: q <= 24'hFF8800;
            8'hF9: q <= 24'hFF9900;
            8'hFA: q <= 24'hFFAA00;
            8'hFB: q <= 24'hFFBB00;
            8'hFC: q <= 24'hFFCC00;
            8'hFD: q <= 24'hFFDD00;
            8'hFE: q <= 24'hFFEE00;
            8'hFF: q <= 24'hFFFF00;
            default: q <= 24'd0;
        endcase
    end
endmodule
