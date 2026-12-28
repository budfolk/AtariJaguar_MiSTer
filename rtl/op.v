// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Objektprozessor: Liste ablaufen, Koepfe zurueckschreiben, Bilddaten holen, Zeilenpuffer fuellen. Quellen: docs/ORIGIN.md.
//
// Vorn laufen die Buszeiten wie am Jaguar gemessen (Buch 5.2, 5.3, 5.9). Ein Zaehler (t_*) stellt dazu nach, wie lange die Punkte
// eines Objekts dauern. Hinten schreibt das Punktwerk (a_*, e*) dieselben Punkte einige Takte spaeter, sobald die Daten da sind.
module op(
    input             clk, reset,
    input             start,                      // neue Zeile: Puffer sind getauscht, von vorn anfangen
    input             half,                       // zweite Haelfte der Zeile (HC Bit 10)
    input      [10:0] vc,
    input      [23:3] olp,
    input             obf_we, obf,                // OBF geschrieben / Merker
    output reg        irq_gpu, irq_stop,
    output reg [63:0] ob,
    // Bus
    output reg        req, we,
    output reg [23:3] adr,
    output            lock, dv,
    output     [63:0] d,
    input             ack, rvalid, dack, refr,       // refr: Bus frischt auf
    input      [63:0] rdata,
    // Farbtabelle, Wert im Takt danach
    output      [7:0] cl_a0, cl_a1,
    input      [15:0] cl_q0, cl_q1,
    // Zeilenpuffer, Baenke fuer gerade und ungerade Halbworte: lesen im Takt e1, schreiben im Takt e2
    output      [8:0] lr_a0, lr_a1,
    output            lr_e, cl_e,                 // Zeilenpuffer, Farbtabelle werden gerade gelesen
    input      [15:0] lr_q0, lr_q1,
    output            lw_e0, lw_e1,
    output      [8:0] lw_a0, lw_a1,
    output     [15:0] lw_d0, lw_d1
);
    reg stw;                                      // Zeilenstart kam, waehrend er auf OBF wartete
    localparam IDLE = 4'd0, H0 = 4'd1, H1 = 4'd2, DEC = 4'd3, SC1 = 4'd4, SC2 = 4'd5, W0 = 4'd6, W2 = 4'd7, DAT = 4'd8, GPU = 4'd9;
    reg   [3:0] st;
    reg  [23:3] ptr;
    reg         stp;                              // Start vorgemerkt
    reg  [10:0] vcs;
    reg         hfs;

    // ---------------------------------------------------------------- Lesedaten zuordnen
    reg   [3:0] tn;                               // Lesen unterwegs, je Eintrag {Kennung, Art}: 0..2 Kopf, 3 Bilddaten
    reg  [23:0] tq;
    reg   [3:0] drop;                             // noch zu verwerfen (Zeile abgebrochen)
    reg         hid, oid;                         // Kennung des Kopfes (wechselt je Kopf) und des gezeichneten Objekts
    wire        rd_ack = ack & ~we;
    wire        rok = rvalid & drop == 4'd0;
    wire        r0 = rok & tq[1:0] == 2'd0, r1 = rok & tq[1:0] == 2'd1 & tq[2] == hid, r2 = rok & tq[1:0] == 2'd2, r3 = rok & tq[1:0] == 2'd3;
    reg         p0v, p1v, p2v;
    reg  [63:0] p0, p1, p2;
    wire [63:0] P0 = r0 ? rdata : p0;
    wire [63:0] P1 = r1 ? rdata : p1;
    wire [63:0] P2 = r2 ? rdata : p2;
    wire        P0v = p0v | r0, P1v = p1v | r1;
    wire        lebt = p0[23:14] != 10'd0 | P2[23:16] >= 8'h20;       // gestrecktes Objekt noch nicht zu Ende
    reg   [1:0] tag;
    wire  [3:0] tnl = tn - {3'd0, rvalid};

    // ---------------------------------------------------------------- Entscheidung am ersten Kopfwort
    wire  [2:0] typ  = P0[2:0];
    wire [10:0] yp   = P0[13:3];
    wire [23:3] lnk  = {ptr[23:22], P0[42:24]};
    wire        on   = vcs >= yp & (P0[23:14] != 10'd0 | typ[0]);     // gestreckt mit HEIGHT 0: REMAINDER entscheidet
    reg         take;
    always @* case (P0[16:14])
        3'd0: take = yp == vcs | yp == 11'h7FF;
        3'd1: take = yp > vcs;
        3'd2: take = yp < vcs;
        3'd3: take = obf;
        3'd4: take = hfs;
        default: take = 0;
    endcase
    wire        bmp  = typ[2:1] == 2'b00;
    wire [23:3] nxt  = bmp | take ? lnk : ptr + 21'd1;

    // ---------------------------------------------------------------- Bilddaten holen
    reg  [23:3] fa;
    reg   [9:0] fl;                               // noch zu holen nach dem ersten
    reg         ff, fl_v;                         // erster Zugriff steht aus / fl gilt
    reg   [1:0] sp;                               // 16 Bit ungestreckt: nur jeder dritte Takt (TRM-Fehler 1)
    reg   [3:0] cr;                               // Phrasen unterwegs oder im Vorrat
    reg         sc;                               // gestrecktes Objekt
    // Angaben fuer das Punktwerk; n_v: Objekt wartet noch darauf
    reg         n_v, n_tw, n_rf, n_rm, n_tr, n_sc, n_id;
    reg   [2:0] n_dep;
    reg   [6:0] n_ix;
    reg   [7:0] n_hs;
    reg   [5:0] n_fp;
    reg   [9:0] n_iw;
    reg  [12:0] n_x;
    reg         a_v, a_id;                        // Punktwerk laeuft, Kennung seines Objekts
    wire        a_out;                            // es ist hinter dem Rand
    wire        pop1;                             // Punktwerk beginnt es
    wire  [2:0] dep  = p1[14:12];
    wire        two  = ~sc & ~p1[46] & dep < 3'd5;                   // zwei Punkte je Takt
    wire [23:3] fan  = ff ? fa : fa + {18'd0, p1[17:15]};            // PITCH erst ab dem zweiten Zugriff
    // Nachgestellte Dauer der Punkte; steht mit, solange der Bus auffrischt
    reg         t_ld, t_run, t_fin, t_cut;
    reg  [15:0] t_n;
    reg   [8:0] t_hr;
    wire  [9:0] iw   = p1[37:28] == 10'd0 ? 10'd1 : p1[37:28];          // 0 ist verboten (TRM), hier wie 1
    wire [15:0] npx  = {iw, 6'd0} >> dep;                            // Punkte im Objekt (24 Bit: Tiefe 5)
    wire  [8:0] t_h1 = t_hr >= 9'h20 ? t_hr - 9'h20 : t_hr;
    wire        t_ad = t_h1 < 9'h20;
    wire        cut  = st == DAT & ~n_v & a_v & a_out & a_id == oid;    // Punktwerk hat den Rand erreicht: nichts mehr holen
    wire        t_lst = sc ? t_ad & t_n <= 16'd1 : t_n <= (two ? 16'd2 : 16'd1);
    wire        t_end = t_fin | t_run & t_lst;
    wire        fgo  = st == DAT & cr != 4'd8 & (ff | fl_v & fl != 10'd0 & sp == 2'd0 & ~t_cut);
    wire        dend  = st == DAT & ~ff & fl_v & (fl == 10'd0 & t_end | t_cut);

    // ---------------------------------------------------------------- Auftraege
    always @* begin
        req = 0; we = 0; adr = ptr; tag = 2'd0;
        case (st)
            H0:  req = 1;
            H1:  begin req = 1; adr = ptr + 21'd1; tag = 2'd1; end
            DEC: if (P0v) begin
                if (bmp & on) begin
                    req = 1;
                    if (typ[0]) begin adr = ptr + 21'd2; tag = 2'd2; end else we = 1;
                end else if (bmp | typ == 3'd3) begin req = 1; adr = nxt; end
            end
            W0:  begin req = 1; we = 1; end
            W2:  begin req = 1; we = 1; adr = ptr + 21'd2; end
            DAT: begin req = fgo; adr = fan; tag = 2'd3; end
            default: ;
        endcase
        if (stp) req = 0;
    end
    assign lock = st != IDLE & st != GPU & ~(st == DAT & p1v & p1[48]);

    // Zurueckschreiben: ungestreckt eine Zeile weiter; gestreckt nach REMAINDER (je Takt eine Zeile)
    reg         w_a, w_b, w_c;                    // angenommen, Daten stehen noch aus
    reg         sr;                               // Streckung rechnet oder ist fertig
    reg   [9:0] s_h;
    reg  [20:0] s_d;
    reg   [8:0] s_r;
    wire  [8:0] s_r1 = {1'b0, rdata[23:16]} - 9'h20;
    wire        s_n  = $signed(s_r1) < 9'sh20 & p0[23:14] != 10'd0;   // erster Schritt
    wire        s_w  = $signed(s_r) < 9'sh20 & s_h != 10'd0;          // weitere
    wire [20:0] dnx = p0[63:43] + {11'd0, P1[27:18]};
    assign dv = w_a ? P1v : w_b ? sr & ~s_w : w_c;
    assign d  = w_a ? {dnx, p0[42:24], p0[23:14] - 10'd1, p0[13:0]} :
                w_b ? {s_d, p0[42:24], s_h, p0[13:0]} : {p2[63:24], s_r[7:0], p2[15:0]};

    always @(posedge clk) begin
        irq_gpu <= 0; irq_stop <= 0;
        // Lesedaten
        if (rvalid) begin
            tq <= {3'd0, tq[23:3]};
            if (drop != 4'd0) drop <= drop - 4'd1;
        end
        tn <= tnl + {3'd0, rd_ack};
        if (rd_ack) tq[3*tnl[2:0] +: 3] <= {tag == 2'd3 ? oid : tag == 2'd0 ? ~hid : hid, tag};
        if (rd_ack & tag == 2'd0) hid <= ~hid;
        if (r0) begin p0 <= rdata; p0v <= 1; end
        if (r1) begin p1 <= rdata; p1v <= 1; end
        if (r2) begin
            p2 <= rdata; p2v <= 1; sr <= 1;
            s_r <= s_n ? s_r1 + {1'b0, rdata[15:8]} : s_r1;
            s_h <= p0[23:14] - {9'd0, s_n};
            s_d <= s_n ? p0[63:43] + {11'd0, p1[27:18]} : p0[63:43];
            if (lebt) begin t_ld <= 1; oid <= ~oid; end
        end else if (sr & s_w) begin
            s_r <= s_r + {1'b0, p2[15:8]}; s_h <= s_h - 10'd1; s_d <= s_d + {11'd0, p1[27:18]};
        end
        if (dack) begin if (w_a) w_a <= 0; else if (w_b) w_b <= 0; else w_c <= 0; end

        // Ablauf
        case (st)
            H0: if (ack) begin st <= H1; p0v <= 0; p1v <= 0; end
            H1: if (ack) st <= DEC;
            DEC: if (P0v) begin
                ob <= P0;
                if (bmp & on) begin
                    if (ack) begin
                        fa <= P0[63:43]; ff <= 1; fl_v <= 0; t_fin <= 0; if (~typ[0]) oid <= ~oid; t_cut <= 0; sc <= typ[0]; sr <= 0; p2v <= 0;
                        if (typ[0]) st <= SC1; else begin st <= DAT; w_a <= 1; end
                    end
                end else if (bmp | typ == 3'd3) begin
                    ptr <= nxt;
                    if (ack) begin st <= H1; p0v <= 0; p1v <= 0; end else st <= H0;
                end else if (typ == 3'd2) begin st <= GPU; irq_gpu <= 1; end
                else begin st <= IDLE; irq_stop <= P0[3]; end
            end
            SC1: if (p0[23:14] != 10'd0) st <= SC2;
                 else if (p2v) begin
                     if (lebt) st <= SC2;
                     else begin st <= H0; ptr <= {ptr[23:22], p0[42:24]}; t_ld <= 0; end
                 end
            SC2: st <= W0;
            W0: if (ack) begin st <= W2; w_b <= 1; end
            W2: if (ack) begin st <= DAT; w_c <= 1; end
            DAT: begin
                if (sp != 2'd0) sp <= sp - 2'd1;
                if (ack) begin
                    fa <= fan; ff <= 0;
                    if (ff) begin if (~sc) t_ld <= 1; end else fl <= fl - 10'd1;
                    sp <= ~sc & (ff | dep == 3'd4) ? 2'd2 : 2'd0;    // beim ersten kann das zweite Kopfwort noch fehlen
                end
                if (dend) begin st <= H0; ptr <= {ptr[23:22], p0[42:24]}; end
            end
            GPU: if (obf_we) begin st <= H0; ptr <= ptr + 21'd1; end
            default: ;
        endcase

        // Dauer der Punkte: gestreckt ab dem dritten Kopfwort, sonst ab dem ersten Datenzugriff (zwei Takte nachgeholt)
        if ((t_ld | r2 & lebt) & p1v & ~n_v) begin
            t_ld <= 0; t_run <= 1; fl_v <= 1; fl <= iw - 10'd1; n_v <= 1;
            t_hr <= {1'b0, P2[7:0]};
            t_n  <= sc ? npx : npx <= (two ? 16'd4 : 16'd2) ? 16'd0 : npx - (two ? 16'd4 : 16'd2);
            n_x  <= {p1[11], p1[11:0]}; n_dep <= dep; n_iw <= iw; n_ix <= p1[44:38]; n_rf <= p1[45]; n_rm <= p1[46]; n_tr <= p1[47];
            n_fp <= p1[54:49]; n_sc <= sc; n_hs <= P2[7:0]; n_tw <= two; n_id <= oid ^ r2;
        end
        if (t_run & ~refr) begin
            if (sc) begin
                t_hr <= t_ad ? t_h1 + {1'b0, n_hs} : t_h1;
                if (t_ad) t_n <= t_n - 16'd1;
            end else t_n <= t_n - (two ? 16'd2 : 16'd1);
            if (t_lst) begin t_run <= 0; t_fin <= 1; end
        end
        if (cut) t_cut <= 1;

        if (start) begin if (st == GPU) stw <= 1; else begin stp <= 1; stw <= 0; end vcs <= vc; hfs <= half; end
        // Wartet er auf OBF, bleibt der Zeilenstart vorgemerkt: Nach OBF laeuft die alte Liste zu Ende, dann gilt er; ohne OBF steht er fuer immer (Buch 2b.5)
        if (stw & st == IDLE & ~start) begin stw <= 0; stp <= 1; end
        if (stp & ~w_a & ~w_b & ~w_c) begin                           // erst angenommene Schreibauftraege beliefern
            stp <= 0; st <= H0; ptr <= olp; drop <= tnl;
            t_run <= 0; t_ld <= 0; t_cut <= 0; n_v <= 0; sp <= 0;
        end else if (pop1) n_v <= 0;
        if (reset) begin
            st <= IDLE; stp <= 0; stw <= 0; tn <= 0; drop <= 0; p0v <= 0; p1v <= 0; w_a <= 0; w_b <= 0; w_c <= 0; sr <= 0;
            t_ld <= 0; t_run <= 0; t_fin <= 0; n_v <= 0; sp <= 0; ff <= 0; fl_v <= 0; hid <= 0; oid <= 0;
        end
    end

    // ---------------------------------------------------------------- Punktwerk, Stufe 0: ein oder zwei Punkte aus der Phrase
    reg         a_tw, a_rf, a_rm, a_tr, a_sc;
    reg   [2:0] a_dep;
    reg   [6:0] a_ix;
    reg   [7:0] a_hs;
    reg   [9:0] a_pl;                             // Phrasen nach dieser
    reg  [12:0] a_x;
    reg   [8:0] a_hr;
    reg   [6:0] a_n;                              // Punkte in der Phrase, 0: wartet auf die naechste
    reg  [63:0] a_sh;
    wire        a_em = ~a_sc | a_hr >= 9'h20;
    wire  [8:0] a_h1 = a_em ? a_hr - 9'h20 : a_hr;
    wire        a_ad = ~a_sc | a_h1 < 9'h20;
    wire        a_go = a_v & a_n != 7'd0;
    wire        a_p2 = a_tw & a_n > 7'd1;
    wire        a_last = a_go & a_ad & a_n <= (a_tw ? 7'd2 : 7'd1);
    wire [12:0] a_x1 = a_rf ? a_x - 13'd1 : a_x + 13'd1;
    wire [12:0] a_x2 = a_rf ? a_x - 13'd2 : a_x + 13'd2;
    wire [11:0] lim  = a_dep == 3'd5 ? 12'd360 : 12'd720;
    wire        in0  = ~a_x[12] & a_x[11:0] < lim, in1 = ~a_x1[12] & a_x1[11:0] < lim;
    assign      a_out = a_rf ? a_x[12] : ~a_x[12] & a_x[11:0] >= lim;         // hinter dem Rand: Objekt zu Ende

    // Vorrat: acht Phrasen mit der Kennung ihres Objekts
    reg  [64:0] f[0:7];
    reg   [2:0] fw, fr;
    reg   [3:0] fc;
    wire [64:0] fq   = f[fr];
    wire        kill = start & st != GPU | stp;
    wire        old  = ~a_v & fc != 4'd0 & fq[64] == a_id;            // Rest eines am Rand beendeten Objekts
    wire        popn = a_v & ~a_out & (a_last | a_n == 7'd0) & a_pl != 10'd0 & fc != 4'd0;     // naechste Phrase ohne Pause
    wire        pop  = pop1 | popn | old;
    assign      pop1 = n_v & ~a_v & fc != 4'd0 & fq[64] == n_id;
    always @(posedge clk) begin
        if (r3) begin f[fw] <= {tq[2], rdata}; fw <= fw + 3'd1; end
        if (pop) fr <= fr + 3'd1;
        fc <= fc + {3'd0, r3} - {3'd0, pop};
        cr <= cr + {3'd0, rd_ack & tag == 2'd3} - {3'd0, pop};
        if (kill | reset) begin fw <= 0; fr <= 0; fc <= 0; cr <= 0; end
    end

    // erster und zweiter Punkt, rechtsbuendig
    reg   [7:0] i0, i1;                           // Nummer in der Farbtabelle
    reg         o0, o1;                           // Farbe 0
    always @* case (a_dep)
        3'd0: begin i0 = {a_ix, a_sh[63]};         i1 = {a_ix, a_sh[62]};         o0 = ~a_sh[63];             o1 = ~a_sh[62]; end
        3'd1: begin i0 = {a_ix[6:1], a_sh[63:62]}; i1 = {a_ix[6:1], a_sh[61:60]}; o0 = a_sh[63:62] == 2'd0;   o1 = a_sh[61:60] == 2'd0; end
        3'd2: begin i0 = {a_ix[6:3], a_sh[63:60]}; i1 = {a_ix[6:3], a_sh[59:56]}; o0 = a_sh[63:60] == 4'd0;   o1 = a_sh[59:56] == 4'd0; end
        3'd3: begin i0 = a_sh[63:56];              i1 = a_sh[55:48];              o0 = a_sh[63:56] == 8'd0;   o1 = a_sh[55:48] == 8'd0; end
        3'd4: begin i0 = 8'd0;                     i1 = 8'd0;                     o0 = a_sh[63:48] == 16'd0;  o1 = a_sh[47:32] == 16'd0; end
        default: begin i0 = 8'd0;                  i1 = 8'd0;                     o0 = a_sh[63:32] == 32'd0;  o1 = 1'b1; end
    endcase
    assign cl_a0 = i0;
    assign cl_a1 = i1;
    reg  [63:0] shn;
    always @* case ({a_dep, a_tw})
        4'd0: shn = a_sh << 1;   4'd1: shn = a_sh << 2;
        4'd2: shn = a_sh << 2;   4'd3: shn = a_sh << 4;
        4'd4: shn = a_sh << 4;   4'd5: shn = a_sh << 8;
        4'd6: shn = a_sh << 8;   4'd7: shn = a_sh << 16;
        4'd8: shn = a_sh << 16;  4'd9: shn = a_sh << 32;
        default: shn = a_sh << 32;
    endcase
    wire  [5:0] fpx = n_fp >> n_dep;              // FIRSTPIX in Punkten der Tiefe
    // Stufe 1 und 2
    reg         b_v0, b_v1, b_cl, b_rm, b_24, c_v0, c_v1, c_rm;
    reg  [12:0] b_x0, b_x1;
    reg  [31:0] b_d;
    reg   [8:0] c_a0, c_a1;
    reg  [15:0] c_p0, c_p1;
    wire [15:0] bp0 = b_cl ? cl_q0 : b_d[31:16];
    wire [15:0] bp1 = b_cl ? cl_q1 : b_d[15:0];
    // Punkt mit gerader Nummer in Bank 0, ungerader in Bank 1; sw: der erste Punkt ist ungerade
    wire        bsw = b_x0[0] & ~b_24;
    wire [12:0] be  = bsw ? b_x1 : b_x0;
    wire [12:0] bo  = bsw ? b_x0 : b_x1;
    assign lr_a0 = b_24 ? b_x0[8:0] : be[9:1];
    assign lr_a1 = b_24 ? b_x0[8:0] : bo[9:1];
    assign lr_e = b_rm & (b_v0 | b_v1);
    assign cl_e = a_go & ~a_dep[2];
    always @(posedge clk) begin
        if (a_go) begin
            if (a_em) a_x <= a_p2 ? a_x2 : a_x1;
            if (a_sc) a_hr <= a_ad ? a_h1 + {1'b0, a_hs} : a_h1;
            if (a_ad) begin a_sh <= shn; a_n <= a_n - (a_p2 ? 7'd2 : 7'd1); end
        end
        if (a_out | a_last & a_pl == 10'd0) a_v <= 0;
        if (popn) begin a_sh <= fq[63:0]; a_n <= 7'd64 >> a_dep; a_pl <= a_pl - 10'd1; end
        if (pop1) begin
            a_v <= 1; a_tw <= n_tw; a_rf <= n_rf; a_rm <= n_rm; a_tr <= n_tr; a_sc <= n_sc; a_dep <= n_dep; a_ix <= n_ix;
            a_hs <= n_hs; a_hr <= {1'b0, n_hs}; a_x <= n_x; a_pl <= n_iw - 10'd1; a_id <= n_id;
            a_sh <= fq[63:0] << (fpx << n_dep); a_n <= (7'd64 >> n_dep) - {1'b0, fpx};
        end
        b_v0 <= a_go & a_em & in0 & ~(a_tr & o0);
        b_v1 <= a_go & a_p2 & in1 & ~(a_tr & o1);
        b_x0 <= a_x; b_x1 <= a_x1; b_d <= a_sh[63:32]; b_cl <= ~a_dep[2]; b_rm <= a_rm; b_24 <= a_dep == 3'd5;
        c_v0 <= b_24 ? b_v0 : bsw ? b_v1 : b_v0;
        c_v1 <= b_24 ? b_v0 : bsw ? b_v0 : b_v1;
        c_a0 <= lr_a0; c_a1 <= lr_a1; c_p0 <= bsw ? bp1 : bp0; c_p1 <= bsw ? bp0 : bp1; c_rm <= b_rm;
        if (kill | reset) begin a_v <= 0; a_n <= 0; b_v0 <= 0; b_v1 <= 0; c_v0 <= 0; c_v1 <= 0; end
    end
    // RMW: vorzeichenbehaftet addieren, begrenzen (CRY: zwei Farbfelder zu 4 Bit, Helligkeit 8 Bit)
    function [3:0] add4(input [3:0] a, input [3:0] b);
        reg [5:0] s;
        begin s = {2'b00, a} + {{2{b[3]}}, b}; add4 = s[5] ? 4'd0 : s[4] ? 4'd15 : s[3:0]; end
    endfunction
    function [7:0] add8(input [7:0] a, input [7:0] b);
        reg [9:0] s;
        begin s = {2'b00, a} + {{2{b[7]}}, b}; add8 = s[9] ? 8'd0 : s[8] ? 8'd255 : s[7:0]; end
    endfunction
    assign lw_e0 = c_v0;
    assign lw_e1 = c_v1;
    assign lw_a0 = c_a0;
    assign lw_a1 = c_a1;
    assign lw_d0 = c_rm ? {add4(lr_q0[15:12], c_p0[15:12]), add4(lr_q0[11:8], c_p0[11:8]), add8(lr_q0[7:0], c_p0[7:0])} : c_p0;
    assign lw_d1 = c_rm ? {add4(lr_q1[15:12], c_p1[15:12]), add4(lr_q1[11:8], c_p1[11:8]), add8(lr_q1[7:0], c_p1[7:0])} : c_p1;
endmodule
