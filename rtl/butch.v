// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Butch: das CD-Laufwerk am Modulschacht, $DFFF00 bis $DFFF2F. Quellen: docs/ORIGIN.md, docs/CD.md.
// Befehle gehen als Wort nach $DFFF0A, Antworten kommen dort zurueck; Daten laufen mit der Geschwindigkeit der Scheibe durch ein FIFO.
// Die Scheibe selbst (Verzeichnis und Sektoren) liefert ein Teil ausserhalb: t_* und z_*.
module butch(
    input             clk, reset,
    // Bus, wortweise, Lesewert im Takt danach
    input             e, we,
    input       [5:1] a,
    input      [15:0] d,
    output reg [15:0] q,
    output            irq,                        // Flanke an Jerrys Eingang fuer fremde Unterbrechungen (J_INT Bit 0)
    // Verzeichnis: {Sitzung, Platz}; Platz 0 = {erster, letzter Titel, Zahl der Eintraege, 0}, 1 = {0, Ende min, s, Bild}, ab 2 {Kennung, min, s, Bild}
    output reg  [7:0] t_a,
    input      [31:0] t_q,                        // im Takt danach
    // Daten ab Sektor z_lba (zaehlt wie auf der Scheibe ab 00:02:00), je z_pop ein Langwort
    output reg        z_neu,
    output reg [19:0] z_lba,
    input             z_da,
    input      [31:0] z_d,
    output            z_pop,
    output reg        b_aus,                      // das BIOS am Schacht ist aus: ab dem ersten Schreiben auf $DFFF00 (aus dem Verhalten des BIOS geschlossen)
    output            ton                         // das Langwort geht an Jerrys Toneingang
);
    // ---------------------------------------------------------------- Register
    reg   [6:0] en;                               // $DFFF00 Bit 0 bis 6
    reg   [1:0] hi;                               // Bit 19, 20
    reg         sent, da;                         // Bit 12: Befehl gesendet, Bit 13: Antwort da
    reg         an, je, fi;                       // $DFFF10 Bit 0, 1, 2
    reg         nie;                              // seit dem Einschalten kein Befehl
    reg  [15:0] ant;
    reg   [3:0] mode;
    reg         ruhe;                             // Bit 14
    reg         ueb;                              // laeuft ueber, seit niemand mehr liest
    wire        r  = e & ~we, w = e & we;
    wire        ds = w & a == 5'd5;               // Befehl
    wire        qu = r & (a == 5'd3 | a == 5'd5); // Antwort gelesen: Bit 12 und 13 weg (gemessen)

    // ---------------------------------------------------------------- FIFO
    reg  [31:0] f[0:15];
    reg   [3:0] fr, fw;
    reg   [4:0] fn;
    reg  [31:0] fq;                               // zuletzt gelesen, steht bei leerem FIFO weiter da
    wire        halb = fn[4:3] != 2'd0;
    // Das untere Wort nimmt den Eintrag heraus: ein Langwort des 68000 ist ein Eintrag (S134: 521 gelesen + 67 verloren = 588 je Sektor)
    wire        fe  = r & (a[5:2] == 4'd9 | a[5:2] == 4'd10);
    wire        pop = fe & a[1] & fn != 5'd0;
    wire [31:0] fv  = fn != 5'd0 ? f[fr] : fq;
    wire        rst = w & a == 5'd9 & d[2:0] == 3'd7;
    // Scheibe: 44100 Langworte je Sekunde, doppelt so viele bei doppelter Geschwindigkeit
    reg         lauf;
    reg  [18:0] acc;
    wire [18:0] an1 = acc + (mode[1] ? 19'd882 : 19'd441);
    wire        lw  = lauf & an1 >= 19'd265909;
    assign      z_pop = lw & z_da;
    assign      ton = z_pop & je;
    wire        rein = z_pop & fi;
    always @(posedge clk) begin
        acc <= ~lauf ? 19'd0 : lw ? an1 - 19'd265909 : an1;
        if (rein & (fn != 5'd16 | pop)) begin f[fw] <= z_d; fw <= fw + 4'd1; end
        if (pop) begin fr <= fr + 4'd1; fq <= fv; end
        fn <= fn + {4'd0, rein & (fn != 5'd16 | pop)} - {4'd0, pop};
        if (rst | reset) begin fr <= 0; fw <= 0; fn <= 0; end
        if (reset) fq <= 32'hFFFF_FFFF;
        // Bit 14 steht in Ruhe bei Tonbetrieb (gemessen), bei Datenbetrieb nur kurz (gemessen, S101), hier: bis zum naechsten Langwort, wenn ein Ueberlauf beginnt
        if (~mode[3]) ruhe <= 1; else if (rein & fn == 5'd16 & ~pop & ~ueb) ruhe <= 1; else if (lw | ~lauf) ruhe <= 0;
        if (pop | rst | reset) ueb <= 0; else if (rein & fn == 5'd16) ueb <= 1;
    end

    // ---------------------------------------------------------------- Unterbrechung: Flanke, nach jedem Lesen des FIFO neu (gemessen)
    wire        pg = en[0] & (en[1] & halb | en[5] & da);
    reg         pgo;
    assign irq = pg & ~pgo;
    always @(posedge clk) pgo <= pg & ~pop & ~reset;

    // ---------------------------------------------------------------- Befehle
    localparam MS = 26591;
    reg  [15:0] c;                                // Befehl
    reg   [6:0] mi, se;                           // Ziel der Suche
    reg  [10:0] ts;                               // Takte bis Bit 12, in 1024
    reg  [26:0] tm;                               // Takte bis zur Antwort
    reg   [3:0] st;                               // 0 Ruhe, 1 einfache Antwort, 2 Verzeichnis kurz, 3 lang, 4 bis 7 Suche nach Titel, 8 Anlauf
    reg   [2:0] nr;
    reg         holz;
    reg   [9:0] tk;
    reg  [15:0] was;
    reg   [1:0] tl;                               // Verzeichnis gelesen
    wire        sess = c[0];
    reg   [7:0] m2, s2, f2;                       // Zeit -> Sektor
    reg   [1:0] rz;
    wire [12:0] sek = {5'd0, m2} * 13'd60 + {5'd0, s2};
    reg  [12:0] sekr;
    wire [19:0] lb = {7'd0, sekr} * 20'd75 + {12'd0, f2};
    always @(posedge clk) begin
        z_neu <= 0; tk <= tk + 10'd1; rz <= {rz[0], 1'b0}; tl <= {tl[0], 1'b0};
        sekr <= sek; if (rz[1]) begin z_lba <= lb < 20'd150 ? 20'd0 : lb - 20'd150; z_neu <= 1; end
        if (qu) begin sent <= 0; da <= 0; end
        if (ts != 11'd0 & &tk) begin ts <= ts - 11'd1; if (ts == 11'd1) sent <= 1; end
        if (tm != 27'd0) tm <= tm - 27'd1;
        case (st)
            4'd1: if (tm == 27'd0) begin
                ant <= was; da <= 1; st <= 0;
                if (c[15:8] == 8'h12) begin st <= 4'd8; tm <= 27'd5000; end
            end
            4'd8: if (tm == 27'd0) begin lauf <= 1; st <= 0; end           // Daten 0,2 ms nach der Antwort (ANNAHME)
            4'd2: if (tm == 27'd0 & nr == 3'd0 & t_q == 32'd0) begin ant <= 16'h0429; da <= 1; st <= 0; end     // keine zweite Sitzung
                else if (tm == 27'd0) begin        // fuenf Worte: erster, letzter Titel, Ende
                ant <= nr == 3'd0 ? {8'h20, t_q[31:24]} : nr == 3'd1 ? {8'h21, t_q[23:16]} : nr == 3'd2 ? {8'h22, t_q[23:16]} : nr == 3'd3 ? {8'h23, t_q[15:8]} : {8'h24, t_q[7:0]};
                da <= 1; nr <= nr + 3'd1; tm <= 27'd157000; t_a <= {sess, 6'd0, nr != 3'd0};
                if (nr == 3'd4) st <= 0;
            end
            4'd3: if (tm == 27'd0) begin           // ohne Ende bis zum naechsten Stopp, je Eintrag fuenf Worte
                ant <= nr == 3'd0 ? {8'h60, t_q[31:24]} : nr == 3'd1 ? {8'h61, t_q[31:24] == 8'hB0 ? 8'h05 : 8'h01} : nr == 3'd2 ? {8'h62, t_q[23:16]} : nr == 3'd3 ? {8'h63, t_q[15:8]} : {8'h64, t_q[7:0]};
                da <= 1; nr <= nr == 3'd4 ? 3'd0 : nr + 3'd1; tm <= nr == 3'd4 ? 27'd1771000 : 27'd157000;
                if (nr == 3'd4) t_a[6:0] <= t_a[6:0] == zahl ? 7'd2 : t_a[6:0] + 7'd1;
            end
            4'd4: begin t_a <= {holz, 7'd2}; st <= 4'd5; end                // Titel im Verzeichnis suchen, erst Sitzung 0, dann 1
            4'd5: st <= 4'd6;
            4'd6: if (t_q[31:24] == c[7:0]) begin {m2, s2, f2} <= t_q[23:0]; rz <= 2'b01; st <= 4'd7; end
                else if (t_a[6:0] == 7'h7F) begin holz <= 1; st <= holz ? 4'd7 : 4'd4; end
                else begin t_a <= t_a + 8'd1; st <= 4'd5; end
            4'd7: begin c[15:8] <= 8'h12; st <= 4'd1; end
            default: ;
        endcase
        if (tl[1] & t_q == 32'd0) begin was <= 16'h0429; st <= 4'd1; end
        else if (tl[1]) begin zahl <= t_q[14:8] + 7'd1; t_a <= {sess, 7'd2}; end
        if (ds) begin
            c <= d; nie <= 0; tk <= 0; ts <= 11'd39;                       // 1,5 ms bis "gesendet"; gemessen 1,2 bis 3
            holz <= 0; nr <= 0; was <= d; tm <= 6 * MS;
            if (st != 4'd3 | d[15:8] == 8'h02) st <= 4'd1;
            case (d[15:8])
                8'h01: begin st <= 4'd4; was <= 16'h0100; tm <= 200 * MS; lauf <= 0; end
                8'h02: begin was <= 16'h0200; tm <= 2300 * MS; lauf <= 0; end
                8'h03: begin st <= 4'd2; tm <= 720 * MS; t_a <= {d[0], 7'd0}; end
                8'h10: begin mi <= d[6:0]; if (st != 4'd3) st <= 0; end
                8'h11: begin se <= d[6:0]; if (st != 4'd3) st <= 0; end
                8'h12: begin was <= 16'h0100; tm <= 200 * MS; lauf <= 0; m2 <= {1'b0, mi}; s2 <= {1'b0, se}; f2 <= d[7:0]; rz <= 2'b01; end
                8'h14: begin st <= 4'd3; tm <= 2400 * MS; t_a <= {d[0], 7'd0}; tl <= 2'b01; lauf <= 0; end
                8'h15: if (d[1:0] == 2'd0) was <= 16'h0429; else begin was <= {8'h17, d[7:0]}; mode <= d[3:0]; end
                8'h18: begin was <= 16'h0100; tm <= 67 * MS; end
                8'h50: was <= 16'h0303;
                default: ;                          // Antwort gleich dem Befehl: fuer $70xx gemessen, sonst ANNAHME
            endcase
            // Sitzung, die es nicht gibt: Fehler wie bei anderen unzulaessigen Werten (Kennung $29 fuer $1500 gemessen, hier ANNAHME)
            if ((d[15:8] == 8'h03 | d[15:8] == 8'h14) & d[7:1] != 7'd0) begin was <= 16'h0429; st <= 4'd1; tl <= 0; end
        end
        if (reset) begin st <= 0; ts <= 0; tm <= 0; sent <= 0; da <= 0; lauf <= 0; mode <= 0; nie <= 1; ant <= 0; rz <= 0; tl <= 0; t_a <= 0; mi <= 0; se <= 0; end
    end
    reg   [6:0] zahl;                             // letzter Platz im Verzeichnis

    // ---------------------------------------------------------------- EEPROM im Laufwerk, $DFFF2E: Bit 0 Auswahl neu, 1 Takt, 2 zum Baustein, 3 vom Baustein
    reg         et;
    wire        ew = w & a == 5'd23;
    wire        edq, eaus, eneu;
    reg         efe;                              // geschrieben: meldet "bereit" bis zum naechsten Takt
    wire [15:0] unused_s;
    eeprom eeprom(.clk(clk), .reset(reset), .tkt(ew & d[1] & ~et), .di(d[2]), .cs(ew & d[0]), .dq(edq), .aus(eaus), .neu(eneu), .s_we(1'b0), .s_a(6'd0), .s_d(16'd0), .s_q(unused_s));
    always @(posedge clk) begin
        if (ew) et <= d[1];
        if (eneu) efe <= 1; else if (ew & d[1] | reset) efe <= 0;
        if (reset) et <= 0;
    end

    // ---------------------------------------------------------------- Schreiben und Lesen
    always @(posedge clk) begin
        if (w) case (a)
            5'd0: begin hi <= d[4:3]; b_aus <= 1; end
            5'd1: en <= d[6:0];
            5'd9: {fi, je, an} <= d[2:0];
            default: ;
        endcase
        case (a)                                   // feste Werte: gemessen, cdtoc.s und breg.s
            5'd0, 5'd22: q <= {11'h010, hi, 3'd0};
            5'd1:  q <= {1'b0, ruhe, da, sent, 2'd0, halb, 2'd0, en};
            5'd2, 5'd4: q <= nie ? 16'h03F0 : 16'h03F1;
            5'd3, 5'd5: q <= ant;
            5'd7, 5'd17: q <= {15'h7FC0, an};
            5'd8:  q <= 16'hFFFF;
            5'd9:  q <= {11'h7FC, fn != 5'd0, 3'd0, an};
            5'd13: q <= 16'h000F;
            5'd11, 5'd15: q <= 16'h0000;
            5'd18, 5'd20: q <= fv[31:16];
            5'd19, 5'd21: q <= fv[15:0];
            5'd23: q <= {1'b0, ruhe, 7'd0, en[6:4], en[3] | edq & (eaus | efe), en[2:1], 1'b0};
            default: q <= 16'h0200;
        endcase
        if (reset) begin b_aus <= 0; hi <= 0; en <= 0; fi <= 0; je <= 0; an <= 0; end
    end
endmodule
