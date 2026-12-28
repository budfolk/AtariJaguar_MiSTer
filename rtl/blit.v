// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Blitter von Tom. Quellen: TRM S. 64 bis 82, Messungen Buch 4, 8.4, 14.4; je Regel siehe docs/ORIGIN.md.
//
// Zwei Teile: Der Adressteil laeuft voraus und stellt die Speicherauftraege eines Schleifendurchgangs in fester Reihenfolge
// (Quelle, Quelle Z, Ziel, Ziel Z lesen, dann Ziel und Ziel Z schreiben). Der Datenteil rechnet, sobald alle gelesenen Werte
// eines Durchgangs da sind, und legt die Schreibdaten in eine Schlange; der Bus holt sie dort ab, wenn der Auftrag dran ist.
// Nur wenn ein einzelner Punkt unterdrueckt werden kann, wartet der Adressteil auf das Ergebnis.
module blit #(parameter [3:0] LANG = 4'd3)(    // so viele Takte spaeter endet ein Blit mit laengerem Rechenweg (an Buch 4 angepasst)
    input             clk, reset,
    // Register, langwortweise ($F02200 + 4 * w_a)
    input             w_e,
    input       [7:2] w_a,
    input      [31:0] w_d,
    input       [7:2] r_a,
    output reg [31:0] r_q,
    output reg        irq,
    output            busy, hoch,                 // hoch: laufender Blit mit BUSHI
    // Bus: Adresse mit m_req, Schreibdaten spaeter (m_late), sonst zugleich
    output            m_req,
    output reg        m_we,
    output            m_late,
    output      [1:0] m_turn,
    output reg [23:3] m_a,
    output reg  [7:0] m_be,
    input             m_ack, m_rvalid,
    input       [5:0] m_due,
    input      [63:0] rdata,
    output            d_v,
    output     [63:0] d,
    input             d_ack, d_still
);
    // ---------------------------------------------------------------- Register
    reg [23:3] b1, b2;                            // Fensteranfang
    reg [20:0] f1, f2;                            // Merker
    reg [15:0] x1, y1, x2, y2, u1, v1;            // Zeiger, u1 und v1 sind die Nachkommastellen von A1
    reg [14:0] cw, ch;                            // Fenster zum Abschneiden
    reg [31:0] st1, sf1, in1, if1, ma2, st2;
    reg [30:0] cmd;
    reg [15:0] nin, nout;
    reg [63:0] srcd, src2, dstd, dstz, sz1, sz2, patd;
    reg [31:0] iinc, zinc;
    reg        stopen;
    wire SRCEN = cmd[0], SRCENZ = cmd[1] & cmd[0], SRCENX = cmd[2], DSTEN = cmd[3], DSTENZ = cmd[4], DSTWRZ = cmd[5], CLIP = cmd[6];
    wire DSTA2 = cmd[11], GOURD = cmd[12], GOURZ = cmd[13], TOPB = cmd[14], TOPN = cmd[15], PATDSEL = cmd[16], ADDDSEL = cmd[17];
    wire [2:0] ZMODE = cmd[20:18];
    wire [3:0] LFU = cmd[24:21];
    assign hoch = busy & cmd[29];
    wire CMPDST = cmd[25], BCOMP = cmd[26], DCOMP = cmd[27], BKGW = cmd[28], SHADE = cmd[30];

    // ---------------------------------------------------------------- Adressteil
    localparam RUHE = 3'd0, REIHE = 3'd1, LAUF = 3'd2, UPF = 3'd3, UP1 = 3'd4, UP2 = 3'd5, HALT = 3'd6, ENDE = 3'd7;
    reg   [2:0] zu;
    reg   [2:0] sp;                               // Schritt: 0 SX, 1 SZX, 2 S, 3 SZ, 4 D, 5 DZ, 6 W, 7 WZ
    reg  [15:0] ic, oc;
    reg         erst;                             // erster Durchgang der Reihe
    reg         cy, cx;                           // Uebertrag aus den Nachkommastellen des Schritts
    wire [20:0] fd = DSTA2 ? f2 : f1, fs = DSTA2 ? f1 : f2;
    wire        phr = fd[17:16] == 2'd0;          // Phrasenbetrieb: das Ziel entscheidet
    wire        inh = BCOMP | DCOMP | ZMODE != 3'd0;
    wire        einzeln = ~phr & inh & ~BKGW;             // ein Punkt kann wegfallen
    // Zeiger und Adressen
    wire [15:0] a2x = f2[15] ? x2 & ma2[15:0] : x2, a2y = f2[15] ? y2 & ma2[31:16] : y2;
    wire        s_seite = ~sp[2];                 // Schritt gehoert zur Quelle
    wire        n2 = s_seite ^ DSTA2;             // Schritt benutzt A2
    wire [15:0] px = n2 ? a2x : x1, py = n2 ? a2y : y1;
    wire [20:0] pf = n2 ? f2 : f1;
    wire [14:0] pm = {1'b0, py[11:0], 2'd0} + (pf[10] ? {2'd0, py[11:0], 1'b0} : 15'd0) + (pf[9] ? {3'd0, py[11:0]} : 15'd0);
    wire [27:0] pw = {13'd0, pm} << pf[14:11];
    wire [26:0] pn = {1'b0, pw[27:2]} + {11'd0, px};                                       // Punktnummer im Fenster
    wire [31:0] pb = {5'd0, pn} << pf[5:3];                                                // Bitnummer
    wire [20:0] pp = pb[26:6];
    wire [20:0] pq = pf[1:0] == 2'd0 ? pp : pf[1:0] == 2'd1 ? {pp[19:0], 1'b0} : pf[1:0] == 2'd2 ? {pp[18:0], 2'd0} : pp + {pp[19:0], 1'b0};
    wire [20:0] pa = (n2 ? b2 : b1) + pq + (sp[0] ? {18'd0, pf[8:6]} : 21'd0);
    wire  [5:0] po = pb[5:0];                                                              // Lage in der Phrase
    // Lage von Quelle und Ziel am Anfang der Reihe: Verschiebung im Phrasenbetrieb
    wire [15:0] sx0 = DSTA2 ? x1 : a2x, dx0 = DSTA2 ? a2x : x1;
    wire  [5:0] so0 = sx0[5:0] << fs[5:3], do0 = dx0[5:0] << fd[5:3];
    reg   [5:0] vs;                               // Verschiebung der Reihe
    reg   [5:0] sl;                               // Lage des zuletzt gelesenen Quellpunkts
    reg   [2:0] bl;                               // Byte unter dem Quellzeiger (Bitvergleich)
    // Punkte je Durchgang
    wire  [6:0] ppp = 7'd64 >> fd[5:3];
    wire  [6:0] nd = ppp - {1'b0, dx0[5:0] & (ppp[5:0] - 6'd1)};                           // Punkte bis zum Ende der Phrase
    wire  [6:0] ni = ~phr ? 7'd1 : fd[5:3] < 3'd3 ? 7'd0 : nd;                             // unter 8 Bit bleibt der Zaehler stehen (Buch 4.3)
    wire        letzt = phr ? fd[5:3] >= 3'd3 & ic <= {9'd0, nd} & ic != 16'd0 : ic == 16'd1;
    wire  [6:0] nb = letzt & phr ? ic[6:0] : nd;                                           // gueltige Punkte
    wire  [6:0] eb = {1'b0, do0} + (nb << fd[5:3]);                                        // Ende in Bit
    function [7:0] ab(input [3:0] n);                                                     // Bytes ab n
        ab = n[3] ? 8'd0 : 8'hFF >> n[2:0];
    endfunction
    wire  [7:0] be_p = ab({1'b0, do0[5:3]}) & ~ab(eb[6:3]);
    wire  [7:0] be_1 = (fd[5:3] <= 3'd3 ? 8'h80 : fd[5:3] == 3'd4 ? 8'hC0 : 8'hF0) >> do0[5:3];
    wire  [7:0] be_d = phr ? be_p : be_1;
    // Einzelpunkt: gelesen wird nur der Punkt, Z hat 16 Bit
    wire  [2:0] pl   = sp[0] ? 3'd4 : pf[5:3];
    wire  [7:0] be_l = (pl <= 3'd3 ? 8'h80 : pl == 3'd4 ? 8'hC0 : 8'hF0) >> po[5:3];
    // Fenster (gemessen): Einzelpunkte fuellen prueft den Punkt selbst. Wird eine Quelle gelesen, zaehlt nur der naechste: Rechts fehlt der
    // letzte Punkt, links wird x = -1 geschrieben, und zwar 65535 Punkte weiter, weil die Adresse X ohne Vorzeichen nimmt. Fuellen in
    // Phrasen prueft beim ersten Durchgang den Punkt, danach den naechsten. Mit Ziel A2 gilt A1 beim Lesen der Quelle; ohne Quelle
    // bleibt das Ergebnis des vorigen Blits stehen.
    reg         dq;
    wire [16:0] uf = {1'b0, u1} + {1'b0, if1[15:0]}, vf = {1'b0, v1} + {1'b0, if1[31:16]};
    wire [15:0] yp1 = f1[20] ? 16'hFFFF : 16'd1, yp2 = f2[20] ? 16'hFFFF : 16'd1;
    wire [15:0] n1x = f1[17:16] == 2'd3 ? x1 + in1[15:0] + {15'd0, uf[16]} : xadd(x1, f1[17:16], f1[19], f1[5:3]);
    wire [15:0] n1y = f1[17:16] == 2'd3 ? y1 + in1[31:16] + {15'd0, vf[16]} : f1[18] ? y1 + yp1 : y1;
    wire        dra = x1[15] | y1[15] | x1[14:0] >= cw | y1[14:0] >= ch;
    wire        drn = n1x[15] | n1y[15] | n1x[14:0] >= cw | n1y[14:0] >= ch;
    wire        draus = CLIP & (DSTA2 ? dq : SRCEN | phr & ~erst ? drn : dra);
    // naechster Schritt
    function [2:0] weiter(input [3:0] ab_hier, input [7:0] an);
        begin
            weiter = 3'd7;
            if (ab_hier <= 4'd6) weiter = 3'd6;
            if (ab_hier <= 4'd5 & an[5]) weiter = 3'd5;
            if (ab_hier <= 4'd4 & an[4]) weiter = 3'd4;
            if (ab_hier <= 4'd3 & an[3]) weiter = 3'd3;
            if (ab_hier <= 4'd2 & an[2]) weiter = 3'd2;
            if (ab_hier <= 4'd1 & an[1]) weiter = 3'd1;
            if (ab_hier == 4'd0 & an[0]) weiter = 3'd0;
        end
    endfunction
    wire [7:0] an  = {DSTWRZ, 1'b1, DSTENZ, DSTEN, SRCENZ, SRCEN, 2'b00};
    wire [7:0] an1 = {DSTWRZ, 1'b1, DSTENZ, DSTEN, SRCENZ, SRCEN, SRCENX & cmd[1], SRCENX};
    wire       les1 = |an1[5:0], les = |an[5:0];
    // Auftrag
    reg         rq, tn, lt;
    reg         lw;                               // zuletzt wurde gelesen
    reg         lk;                               // Art der offenen Leseauftraege: Bit 23
    reg   [3:0] on;                               // offene Leseauftraege
    reg   [2:0] itn;                              // Durchgaenge, deren Schreibdaten noch nicht abgeholt sind
    assign m_req  = rq & ~wart & (~m_we | lt | d_v);
    assign m_late = lt;
    reg         lm;                               // zuletzt aus dem Modul gelesen: dort steckt der Wechseltakt schon im Zugriff
    assign m_turn = ~tn ? 2'd0 : {1'b0, SHADE} + {1'b0, ~lm};                                      // Lesen, dann Schreiben (TRM S. 69); SRCSHADE einer mehr
    reg   [1:0] ps2;                              // mit DSTEN kostet ein weggefallener Punkt so viel wie ein geschriebener (Buch 4.7)
    wire        frei = (~rq | m_ack | zur & ~DSTEN) & ps2 == 2'd0;
    wire        schr = sp[2] & sp[1];
    reg         gem;                              // Durchgang schon an den Datenteil gemeldet
    reg         ent, ja;                          // Entscheidung ueber den Einzelpunkt liegt vor, er wird geschrieben
    wire        mel = zu == LAUF & schr & ~gem & itn < 3'd3;                               // melden, sobald alles gelesen ist
    wire        lang = einzeln & (DSTWRZ | stopen);                                        // hier wird die Entscheidung abgewartet
    wire        ok_w = gem & (~lang | ent);
    wire        aus = draus | lang & ent & ~ja;                                            // nicht schreiben
    // Einzelpunkt: Der Auftrag liegt schon bereit, gilt aber erst mit der Entscheidung; faellt der Punkt weg, wird er zurueckgezogen
    wire        kurz = einzeln & ~lang;
    // Ein Punkt ausserhalb des Fensters wartet nicht auf seinen Vergleich. Es zaehlt nur das Ergebnis des laufenden Punkts, des letzten in der Reihe.
    wire        re = rech & inr == 2'd1;
    wire        zur = wart & re & weg0;
    reg         wart;
    wire        ok_r = ~(on != 4'd0 & lk != pa[20]) & on < 4'd6 & itn < 3'd3;
    wire        lad = zu == LAUF & frei & (schr ? ok_w & ~aus : ok_r);
    wire        ueb = zu == LAUF & schr & ok_w & aus;                                      // Schreiben faellt aus
    wire        ende_d = ueb | lad & (sp == 3'd7 | sp == 3'd6 & ~DSTWRZ);                  // Durchgang fertig
    // Zeiger weiterstellen: Quelle nach dem Lesen (samt Z), Ziel am Ende des Durchgangs
    wire        st_q = lad & (sp == 3'd0 & ~(SRCENX & cmd[1]) | sp == 3'd1 | sp == 3'd2 & ~SRCENZ | sp == 3'd3);
    wire        st_1 = DSTA2 ? st_q : ende_d, st_2 = DSTA2 ? ende_d : st_q;
    function [15:0] xadd(input [15:0] x, input [1:0] art, input minus, input [2:0] ps);
        reg [15:0] m;
        begin
            m = (16'd64 >> ps) - 16'd1;
            case (art)
                2'd0: xadd = (x | m) + 16'd1;
                2'd1: xadd = minus ? x - 16'd1 : x + 16'd1;
                default: xadd = x;
            endcase
        end
    endfunction
    wire        stopp = einzeln & ent & ~ja & stopen & ~BKGW;
    reg         hs, hr;                           // angehalten und beantwortet

    assign busy = zu != RUHE;
    wire   los = w_e & w_a == 6'h0E;

    // ---------------------------------------------------------------- Datenteil
    // gemeldete Durchgaenge: {Byte unter dem Quellzeiger, Punkte uebrig (3), schreiben, Lesen noetig, be, Lage Ziel, Verschiebung oder Lage der Quelle}
    localparam IW = 28;
    reg [IW-1:0] i0, i1, i2;
    reg   [1:0] inr;
    wire [IW-1:0] ineu = {bl, ic[2:0] - 3'd1, ~draus, erst ? les1 : les, be_d, do0, phr ? vs : sl};
    // welche Werte unterwegs sind: {letzter des Durchgangs, Art}
    reg   [3:0] t0, t1, t2, t3, t4, t5;
    wire  [2:0] tz = on[2:0] - {2'd0, m_rvalid};
    wire  [2:0] ar = t0[2:0];
    reg   [1:0] fer;                              // Durchgaenge mit allen Werten
    wire        rech = inr != 2'd0 & (~i0[20] | fer != 2'd0);
    wire        lz = lad & ~schr & weiter({1'b0, sp} + 4'd1, erst ? an1 : an) >= 3'd6;     // letzter Leseauftrag
    // Stufe 1: ausrichten
    function [63:0] sch(input [63:0] h, input [63:0] l, input [5:0] n);                    // {h, l} um n Bit nach links
        reg [127:0] t;
        begin t = {h, l} << n; sch = t[127:64]; end
    endfunction
    function [63:0] voll(input [63:0] v, input [2:0] ps);                                  // untersten Punkt vervielfachen
        case (ps)
            3'd0, 3'd1, 3'd2, 3'd3: voll = {8{v[7:0]}};
            3'd4: voll = {4{v[15:0]}};
            default: voll = {2{v[31:0]}};
        endcase
    endfunction
    function [63:0] eins(input [63:0] v, input [5:0] o, input [5:0] ziel, input [2:0] ps);                   // Punkt an Lage o nach unten, vervielfacht
        reg [63:0] t; reg [1:0] ab2;
        begin
            // 2 Bit je Punkt: Das Byte wird je nach Abstand 0, 1, 2, 3 um 0, 1, 1, 0 Punkte gedreht statt um 0, 1, 2, 3 (gemessen)
            ab2 = o[2:1] - ziel[2:1];
            t = v >> (ps == 3'd1 ? {3'd7 - o[5:3], 3'd0} : 6'd0 - o - (6'd1 << ps));
            if (ps == 3'd1 & ^ab2) t[7:0] = {t[5:0], t[7:6]};
            case (ps)
                3'd0: eins = {64{t[0]}};
                3'd2: eins = {16{t[3:0]}};
                default: eins = voll(t, ps);
            endcase
        end
    endfunction
    wire        q_da = SRCEN | SRCENX;
    wire        q_by = fs[5:3] < 3'd3 & fd[5:3] >= 3'd3;                                   // kleine Quelle, grosses Ziel: nur byteweise ausgerichtet (gemessen)
    wire  [5:0] iv = i0[5:0], io = i0[11:6];
    // SRCSHADE im Phrasenbetrieb: Der Jaguar schattiert den ausgerichteten Wert, legt ihn ins Quellregister zurueck und richtet noch
    // einmal aus, beide Male gegen die gerade gelesene Phrase. Mit versetzter Quelle sind die Punkte dadurch vertauscht (gemessen).
    wire [63:0] s_a = phr ? (q_da & iv != 6'd0 ? sch(SHADE ? srcd : src2, srcd, iv) : srcd) : q_da ? eins(srcd, q_by ? {iv[5:3], 3'd0} : iv, io, q_by ? 3'd3 : fs[5:3]) : voll(srcd, fd[5:3]);
    wire [63:0] z_a = phr ? (q_da & iv != 6'd0 ? sch(sz2, sz1, iv) : sz1) : SRCENZ ? eins(sz1, iv, io, fs[5:3]) : voll(sz1, fd[5:3]);
    wire [63:0] d_a = phr | ~DSTEN ? (phr ? dstd : voll(dstd, fd[5:3])) : eins(dstd, io, io, fd[5:3]);
    wire [63:0] e_a = phr | ~DSTENZ ? (phr ? dstz : voll(dstz, 3'd4)) : eins(dstz, io, io, 3'd4);
    wire  [7:0] bby = srcd[{3'd7 - i0[27:25], 3'd0} +: 8];
    reg         p1;
    reg  [63:0] s, z, dd, dz, pt, roh;
    reg   [5:0] siv;
    reg   [7:0] pbe, bby1;
    reg   [5:0] plo;
    reg         pwr;
    // Stufe 2: rechnen
    function [15:0] add16(input [15:0] a, input [15:0] b, input c, input tb, input tn1);   // Farbe und Helligkeit, begrenzt
        reg [8:0] l; reg [4:0] m, h;
        begin
            l = {1'b0, a[7:0]} + {1'b0, b[7:0]} + {8'd0, c & ~(tb & ~tn1)};          // TOPBEN allein: ohne Uebertrag aus den Nachkommastellen (gemessen)
            m = {1'b0, a[11:8]} + {1'b0, b[11:8]} + {4'd0, l[8]};                 // der Uebertrag laeuft immer mit, sichtbar wird er im mittleren Halbbyte nur mit TOPBEN (gemessen)
            h = {1'b0, a[15:12]} + {1'b0, b[15:12]} + {4'd0, (tb | tn1) & m[4]};
            add16[7:0] = ~tb & l[8] != b[7] ? {8{l[8]}} : l[7:0];
            add16[15:8] = {h[3:0], m[3:0] - {3'd0, ~tb & l[8]}};
            if (tb & tn1 & h[4] != b[15]) add16 = {16{h[4]}};
        end
    endfunction
    function [15:0] addz(input [15:0] a, input [15:0] b, input c);
        reg [16:0] g;
        begin g = {1'b0, a} + {1'b0, b} + {16'd0, c}; addz = g[16] != b[15] ? {16{g[16]}} : g[15:0]; end
    endfunction
    // SRCSHADE: + B_IINC; ohne GOURZ und ohne DSTEN stattdessen + Zielregister (TRM-Fehler 9, so gemessen)
    wire [63:0] sh = GOURZ | DSTEN ? {add16(s[63:48], iinc[31:16], 1'b0, TOPB, TOPN), add16(s[47:32], iinc[31:16], 1'b0, TOPB, TOPN),
                              add16(s[31:16], iinc[31:16], 1'b0, TOPB, TOPN), add16(s[15:0], iinc[31:16], 1'b0, TOPB, TOPN)}
                           : {add16(dd[63:48], s[63:48], 1'b0, TOPB, TOPN), add16(dd[47:32], s[47:32], 1'b0, TOPB, TOPN),
                              add16(dd[31:16], s[31:16], 1'b0, TOPB, TOPN), add16(dd[15:0], s[15:0], 1'b0, TOPB, TOPN)};
    wire [63:0] sq = ~SHADE ? s : siv != 6'd0 ? sch(roh, sh, siv) : sh;
    wire [63:0] lf = ({64{LFU[0]}} & ~sq & ~dd) | ({64{LFU[1]}} & ~sq & dd) | ({64{LFU[2]}} & sq & ~dd) | ({64{LFU[3]}} & sq & dd);
    wire [63:0] su = {add16(dd[63:48], sq[63:48], 1'b0, TOPB, TOPN), add16(dd[47:32], sq[47:32], 1'b0, TOPB, TOPN),
                      add16(dd[31:16], sq[31:16], 1'b0, TOPB, TOPN), add16(dd[15:0], sq[15:0], 1'b0, TOPB, TOPN)};
    wire [63:0] er = ADDDSEL ? su : PATDSEL | GOURD ? pt : lf;                      // ADDDSEL geht vor (gemessen)
    // Vergleicher: ein Bit je Byte, 1 = unterdruecken
    wire [63:0] vg = (CMPDST ? dd : s) ^ pt;
    wire  [7:0] g8 = {vg[63:56] == 8'd0, vg[55:48] == 8'd0, vg[47:40] == 8'd0, vg[39:32] == 8'd0, vg[31:24] == 8'd0, vg[23:16] == 8'd0, vg[15:8] == 8'd0, vg[7:0] == 8'd0};
    wire  [7:0] dc = fd[5:3] == 3'd3 ? g8 : {{2{&g8[7:6]}}, {2{&g8[5:4]}}, {2{&g8[3:2]}}, {2{&g8[1:0]}}};
    function zi(input [15:0] a, input [15:0] b, input [2:0] m);
        zi = m[0] & a < b | m[1] & a == b | m[2] & a > b;
    endfunction
    wire  [3:0] zc = {zi(z[63:48], dz[63:48], ZMODE), zi(z[47:32], dz[47:32], ZMODE), zi(z[31:16], dz[31:16], ZMODE), zi(z[15:0], dz[15:0], ZMODE)};
    wire  [7:0] weg = (DCOMP ? dc : 8'd0) | {{2{zc[3]}}, {2{zc[2]}}, {2{zc[1]}}, {2{zc[0]}}} | (BCOMP ? ~bby1 : 8'd0);
    reg         weg1;                             // Einzelpunkt faellt weg, schon in Stufe 1 entschieden
    wire [15:0] vg0 = (CMPDST ? d_a[15:0] : s_a[15:0]) ^ (fd[5:3] == 3'd3 ? {2{patd[7:0]}} : patd[15:0]);
    wire        weg0 = DCOMP & vg0[7:0] == 8'd0 & (fd[5:3] == 3'd3 | vg0[15:8] == 8'd0) | zi(z_a[15:0], e_a[15:0], ZMODE) | BCOMP & ~bby[i0[24:22]];      // Bit (Rest - 1) mod 8 (Buch 14.4)
    wire  [7:0] nim = phr ? pbe & ~weg : {8{~weg1}};
    wire [63:0] nm = {{8{nim[7]}}, {8{nim[6]}}, {8{nim[5]}}, {8{nim[4]}}, {8{nim[3]}}, {8{nim[2]}}, {8{nim[1]}}, {8{nim[0]}}};
    wire [63:0] ev = phr ? er : voll(er, fd[5:3]);
    wire [63:0] zv = phr ? z : {4{z[15:0]}};
    // unter 8 Bit: nur die Bits des Punktes, der Rest des Bytes aus dem Zielregister
    wire [63:0] pmk = fd[5:3] >= 3'd3 | phr ? {64{1'b1}} : ~({64{1'b1}} >> (7'd1 << fd[5:3])) >> plo;
    reg  [63:0] dstd1;
    wire [63:0] ou  = ev & nm & pmk | (phr | fd[5:3] < 3'd3 ? dstd1 : dd) & ~(nm & pmk);
    wire [63:0] oz  = zv & nm | dz & ~nm;
    // Verlauf
    wire [16:0] c3 = {1'b0, srcd[63:48]} + {1'b0, iinc[15:0]}, c2 = {1'b0, srcd[47:32]} + {1'b0, iinc[15:0]},
                c1 = {1'b0, srcd[31:16]} + {1'b0, iinc[15:0]}, c0 = {1'b0, srcd[15:0]} + {1'b0, iinc[15:0]};
    wire [16:0] e3 = {1'b0, sz2[63:48]} + {1'b0, zinc[15:0]}, e2 = {1'b0, sz2[47:32]} + {1'b0, zinc[15:0]},
                e1 = {1'b0, sz2[31:16]} + {1'b0, zinc[15:0]}, e0 = {1'b0, sz2[15:0]} + {1'b0, zinc[15:0]};
    // Schlange der Schreibdaten
    reg  [63:0] wf[0:7];
    reg   [2:0] wr, rr;
    reg   [3:0] wn;
    reg         zz;                               // Z des letzten Durchgangs noch ablegen
    reg  [63:0] zr;
    wire        ab1 = p1 & pwr & (phr | ~weg1 | BKGW);
    wire        push = ab1 | zz;
    wire [63:0] pd = zz ? zr : ou;
    wire        pop = d_ack | m_ack & m_we & ~m_late;
    assign d_v = wn != 4'd0;
    assign d   = wf[rr];
    always @(posedge clk) if (push) wf[wr] <= pd;
    reg   [7:0] wl;                               // zu jedem Eintrag: letzter seines Durchgangs
    wire        d_fert = pop & wl[rr];
    reg   [3:0] sz;                               // Takte seit dem letzten Auftrag
    wire        ohne = p1 & ~ab1;                 // Durchgang ohne Schreiben ist hier zu Ende

    always @(posedge clk) begin
        irq <= 0;
        // --------------------------- Register
        if (w_e) case (w_a)
            6'h00: b1 <= w_d[23:3];
            6'h01: f1 <= w_d[20:0];
            6'h02: begin cw <= w_d[14:0]; ch <= w_d[30:16]; end
            6'h03: begin x1 <= w_d[15:0]; y1 <= w_d[31:16]; end
            6'h04: st1 <= w_d;
            6'h05: sf1 <= w_d;
            6'h06: begin u1 <= w_d[15:0]; v1 <= w_d[31:16]; end
            6'h07: in1 <= w_d;
            6'h08: if1 <= w_d;
            6'h09: b2 <= w_d[23:3];
            6'h0A: f2 <= w_d[20:0];
            6'h0B: ma2 <= w_d;
            6'h0C: begin x2 <= w_d[15:0]; y2 <= w_d[31:16]; end
            6'h0D: st2 <= w_d;
            6'h0E: cmd <= w_d[30:0];
            6'h0F: begin nin <= w_d[15:0]; nout <= w_d[31:16]; end
            6'h10: srcd[31:0] <= w_d;
            6'h11: srcd[63:32] <= w_d;
            6'h12: dstd[31:0] <= w_d;
            6'h13: dstd[63:32] <= w_d;
            6'h14: dstz[31:0] <= w_d;
            6'h15: dstz[63:32] <= w_d;
            6'h16: sz1[31:0] <= w_d;
            6'h17: sz1[63:32] <= w_d;
            6'h18: sz2[31:0] <= w_d;
            6'h19: sz2[63:32] <= w_d;
            6'h1A: patd[31:0] <= w_d;
            6'h1B: patd[63:32] <= w_d;
            6'h1C: iinc <= w_d;
            6'h1D: zinc <= w_d;
            6'h1E: stopen <= w_d[2];
            6'h1F: begin patd[7:0] <= w_d[23:16]; srcd[15:0] <= w_d[15:0]; end
            6'h20: begin patd[23:16] <= w_d[23:16]; srcd[31:16] <= w_d[15:0]; end
            6'h21: begin patd[39:32] <= w_d[23:16]; srcd[47:32] <= w_d[15:0]; end
            6'h22: begin patd[55:48] <= w_d[23:16]; srcd[63:48] <= w_d[15:0]; end
            6'h23: begin sz1[15:0] <= w_d[31:16]; sz2[15:0] <= w_d[15:0]; end
            6'h24: begin sz1[31:16] <= w_d[31:16]; sz2[31:16] <= w_d[15:0]; end
            6'h25: begin sz1[47:32] <= w_d[31:16]; sz2[47:32] <= w_d[15:0]; end
            6'h26: begin sz1[63:48] <= w_d[31:16]; sz2[63:48] <= w_d[15:0]; end
            default: ;
        endcase
        // --------------------------- Adressteil
        if (m_ack) rq <= 0;
        if (lad) begin
            rq <= 1; m_we <= schr; m_a <= pa; m_be <= schr ? be_d : phr ? 8'hFF : be_l; lt <= schr; tn <= schr & lw; lw <= ~schr;
            sp <= weiter({1'b0, sp} + 4'd1, erst ? an1 : an);
            if (~schr) begin lk <= pa[20]; lm <= pa[20] & pa[19:17] != 3'd7; end
            if (~schr & ~sp[2] & ~sp[0]) begin sl <= po; bl <= po[5:3]; if (DSTA2) dq <= dra; end
        end
        if (ps2 != 2'd0) ps2 <= ps2 - 2'd1; else if (zur & DSTEN) ps2 <= 2'd1;
        if (wart & re) begin wart <= 0; if (weg0 & ~lad) rq <= 0; end
        if (lad & schr & kurz & ~ent) begin wart <= ~re; if (re & weg0) rq <= 0; end
        if (lad & schr & kurz & ent & ~ja) rq <= 0;
        if (re) begin ent <= 1; ja <= ~weg0; end
        if (mel) begin gem <= 1; ent <= 0; end
        if (st_1) begin
            x1 <= n1x; y1 <= n1y; if (f1[17:16] == 2'd3) begin u1 <= uf[15:0]; v1 <= vf[15:0]; end
            if (~DSTA2) dq <= drn;
        end
        if (st_2) begin x2 <= xadd(x2, f2[17:16], f2[19], f2[5:3]); if (f1[18]) y2 <= y2 + yp2; end      // YADD1 wirkt nur aus A1_FLAGS, dann auf beide (Buch 14.4)
        case (zu)
            RUHE: ;
            REIHE: begin
                ic <= nin; erst <= 1; gem <= 0; ent <= 0; vs <= so0 - do0; sl <= so0; bl <= so0[5:3];
                sp <= weiter(4'd0, an1); zu <= nin == 16'd0 ? ENDE : LAUF;
            end
            LAUF: if (ende_d) begin
                ic <= ic - {9'd0, ni}; erst <= 0; gem <= 0; ent <= 0; sp <= weiter(4'd2, an);
                if (letzt) zu <= oc == 16'd1 ? ENDE : cmd[8] ? UPF : cmd[9] ? UP1 : cmd[10] ? UP2 : REIHE;
                if (letzt) begin oc <= oc - 16'd1; ic <= 16'd0; end
                if (ueb & stopp) begin hs <= 1; hr <= 0; end
                if (ueb & stopp & ~letzt) zu <= HALT;
            end
            HALT: if (hr) begin hs <= 0; zu <= LAUF; end
            UPF: begin {cx, u1} <= {1'b0, u1} + {1'b0, sf1[15:0]}; {cy, v1} <= {1'b0, v1} + {1'b0, sf1[31:16]}; zu <= cmd[9] ? UP1 : cmd[10] ? UP2 : REIHE; end
            UP1: begin x1 <= x1 + st1[15:0] + {15'd0, cx}; y1 <= y1 + st1[31:16] + {15'd0, cy}; cx <= 0; cy <= 0; zu <= cmd[10] ? UP2 : REIHE; end
            UP2: begin x2 <= x2 + st2[15:0]; y2 <= y2 + st2[31:16]; zu <= REIHE; end
            ENDE: if (~rq & (~(SHADE | einzeln) | sz >= LANG) & inr == 2'd0 & on == 4'd0 & ~p1 & ~zz & d_still) begin zu <= RUHE; irq <= 1; end
        endcase
        if (w_e & w_a == 6'h1E & hs) begin
            if (w_d[0]) hr <= 1;
            if (w_d[1]) begin hs <= 0; zu <= ENDE; end
        end
        if (los & ~w_d[7]) begin zu <= REIHE; oc <= nout; cx <= 0; cy <= 0; lw <= 0; hs <= 0; end
        // --------------------------- Datenteil
        // Leseauftraege verfolgen
        on <= on + {3'd0, lad & ~schr} - {3'd0, m_rvalid};
        if (m_rvalid) begin t0 <= t1; t1 <= t2; t2 <= t3; t3 <= t4; t4 <= t5; end
        if (lad & ~schr) case (tz)
            3'd0: t0 <= {lz, sp}; 3'd1: t1 <= {lz, sp}; 3'd2: t2 <= {lz, sp}; 3'd3: t3 <= {lz, sp}; 3'd4: t4 <= {lz, sp}; default: t5 <= {lz, sp};
        endcase
        fer <= fer + {1'b0, m_rvalid & t0[3]} - {1'b0, rech & i0[20]};
        if (m_rvalid) case (ar)
            3'd0, 3'd2: begin src2 <= srcd; srcd <= rdata; end
            3'd1, 3'd3: begin sz2 <= sz1; sz1 <= rdata; end
            3'd4: dstd <= rdata;
            default: dstz <= rdata;
        endcase
        // Meldungen
        case ({mel, rech})
            2'b10: begin if (inr == 2'd0) i0 <= ineu; else if (inr == 2'd1) i1 <= ineu; else i2 <= ineu; inr <= inr + 2'd1; end
            2'b01: begin i0 <= i1; i1 <= i2; inr <= inr - 2'd1; end
            2'b11: begin i0 <= inr == 2'd1 ? ineu : i1; i1 <= inr == 2'd2 ? ineu : i2; i2 <= ineu; end
            default: ;
        endcase
        p1 <= rech;
        if (rech) begin
            s <= s_a; roh <= srcd; siv <= phr & q_da ? iv : 6'd0; z <= z_a; dd <= d_a; dz <= e_a; pt <= phr ? patd : voll(patd, fd[5:3]); dstd1 <= dstd; pbe <= i0[19:12]; plo <= io;
            bby1 <= bby; weg1 <= weg0; pwr <= i0[21];
            if (GOURD) begin                          // mit SRCSHADE faellt der Uebertrag aus den Nachkommastellen weg (gemessen)
                patd <= {add16(patd[63:48], iinc[31:16], c3[16] & ~SHADE, TOPB, TOPN), add16(patd[47:32], iinc[31:16], c2[16] & ~SHADE, TOPB, TOPN),
                         add16(patd[31:16], iinc[31:16], c1[16] & ~SHADE, TOPB, TOPN), add16(patd[15:0], iinc[31:16], c0[16] & ~SHADE, TOPB, TOPN)};
                srcd <= {c3[15:0], c2[15:0], c1[15:0], c0[15:0]};
            end
            if (GOURZ) begin
                sz1 <= {addz(sz1[63:48], zinc[31:16], e3[16]), addz(sz1[47:32], zinc[31:16], e2[16]),
                        addz(sz1[31:16], zinc[31:16], e1[16]), addz(sz1[15:0], zinc[31:16], e0[16])};
                sz2 <= {e3[15:0], e2[15:0], e1[15:0], e0[15:0]};
            end
        end
        zz <= ab1 & DSTWRZ; if (p1) zr <= oz;
        // Schlange
        if (push) wr <= wr + 3'd1;
        if (pop) begin rr <= rr + 3'd1; end
        if (push) wl[wr] <= zz | ~DSTWRZ;
        if (rq) sz <= 0; else if (~&sz) sz <= sz + 4'd1;
        wn <= wn + {3'd0, push} - {3'd0, pop};
        itn <= itn + {2'd0, mel} - {2'd0, d_fert} - {2'd0, ohne};
        if (reset) begin
            zu <= RUHE; rq <= 0; on <= 0; itn <= 0; inr <= 0; fer <= 0; p1 <= 0; zz <= 0; wr <= 0; rr <= 0; wn <= 0; hs <= 0; stopen <= 0; gem <= 0; ent <= 0; cmd <= 0;
            lt <= 0; tn <= 0; dq <= 0; wart <= 0; ps2 <= 0; m_we <= 0; sz <= 0; ic <= 16'hFFFE;                  // B_CMD liest nach dem Einschalten $FFFE0805 (Buch 14.4)
        end
    end

    // ---------------------------------------------------------------- Lesen: Zeiger an verschobenen Adressen (Buch 14.6)
    wire [15:0] stat = {1'b0, zu == UP2, zu == UP1, zu == LAUF | zu == HALT, ~busy, m_req & m_we, 1'b0, 1'b0, zu == HALT | on != 4'd0 & sp > 3'd4,
                        1'b0, on != 4'd0 & sp <= 3'd4, 2'b00, ~busy, zu == HALT, ~busy | zu == HALT} ;
    always @* case (r_a)
        6'h01, 6'h21: r_q = {y1, x1};
        6'h0B: r_q = {y2, x2};
        6'h0E: r_q = {ic, stat};
        default: r_q = 32'd0;
    endcase
endmodule
