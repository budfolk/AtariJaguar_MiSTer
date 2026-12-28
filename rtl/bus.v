// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Toms Speicherweg: Vorrang, DRAM-Seite, Auffrischen, Ausfuehrung am SDRAM. Quellen: docs/ORIGIN.md.
//
// Zwei Zeiten: Der Zuschlag (ack) faellt in Jaguar-Zeit, ein Auftrag belegt den Bus so lange wie am Jaguar (Treffer 2 Takte,
// neue Seite 2 + MISS, Auffrischen REFC). Der SDRAM fuehrt die Auftraege in derselben Reihenfolge aus, sobald er kann; weil er
// bei neuen Seiten schneller ist, holt er kleine Rueckstaende wieder auf. Lesedaten meldet deshalb immer rvalid.
// Ist der Bus einige Takte frei, geht er an den 68000 zurueck; wer ihn danach will, wartet TAKE Takte (Buch 3.4, Messreihen gdram).
module bus #(parameter N = 4, parameter [2:0] MISS = 3'd3, parameter [2:0] REFC = 3'd3, parameter [2:0] REFH = 3'd6, parameter [2:0] TAKE = 3'd6, parameter [1:0] RUECK = 2'd1, parameter [3:0] KH = 4'd8, parameter OPT = 1)(
    input                 clk, reset,
    input           [3:0] refrate,
    input           [3:0] romt,                   // Takte je Modulzugriff
    input           [1:0] romw,                   // Breite des Moduls: 0 = 8, 1 = 16, 2 = 32 Bit
    input          [31:0] bank,                   // Baenke des Moduls (mbank.v)
    input                 cd_an,                  // CD-Laufwerk angeschlossen: $DFFF00 bis $DFFF3F sind Register
    input                 bank_neu, romfrei,      // Baenke wechseln gerade / Modul beschreibbar
    // Objektprozessor: haelt den Bus mit op_lock auch zwischen seinen Auftraegen
    input                 op_req, op_we, op_lock,
    input          [23:3] op_a,
    input                 op_dv,                  // Schreibdaten liegen an (duerfen nach dem Zuschlag kommen)
    input          [63:0] op_d,
    output                op_ack, op_rvalid, op_dack,   // op_dack: Schreibdaten uebernommen
    output                refr,                         // Bus frischt auf
    // uebrige Teilnehmer, 0 hat den hoechsten Vorrang; m_sel nennt den gewaehlten, dessen Auftrag liegt dann an
    input         [N-1:0] m_req,
    input                 m_keep,                 // gleich kommt ein Auftrag: Bus nicht zurueckgeben
    output          [1:0] m_sel,
    input                 m_we,
    input          [23:3] m_a,
    input           [7:0] m_be,
    input          [63:0] m_d,
    input                 m_late,
    input           [1:0] m_turn,         // m_late: Schreibdaten kommen spaeter ueber l_*; m_turn: so viele Takte Pause vor dem Auftrag
    input                 l_dv,
    input          [63:0] l_d,
    output                l_dack,
    output                l_still,                // keine Registerschreibauftraege mehr unterwegs
    output        [N-1:0] m_ack, m_rvalid,
    output reg      [5:0] m_due,                  // mit m_ack: so viele Takte spaeter gelten die Lesedaten am Jaguar
    output reg     [63:0] rdata,
    // Register und Jerry ($F00000 bis $FFFFFF), wortweise; Lesewert im Takt nach io_e
    output reg            io_e, io_we,
    output reg            io_cd,                  // statt dessen ein Register des Laufwerks
    output reg     [16:1] io_a,
    output reg     [15:0] io_d,
    output         [15:0] io_h,                   // mit dem unteren Wort eines Langworts: das obere dazu
    input          [15:0] io_q,
    // zu sdram.v
    input                 ready,
    output reg            c_tgl, c_we, c_ref, c_rom, c_hit,      // c_hit: Seite ist am SDRAM schon offen
    output reg     [23:3] c_a,
    output reg      [7:0] c_be,
    output reg     [63:0] c_d,
    input          [63:0] s_rdata
);
    // ---------------------------------------------------------------- Zuschlag
    reg   [5:0] bz;                               // Takte, bis der Bus frei ist
    reg         pv;                               // DRAM-Seite offen
    reg  [23:11] pg;
    reg   [9:0] rt;                               // Auffrischen: ein Platz je 64 * (REFRATE + 1) Takte
    reg         rb, olk, fl;                      // fl: Rest nach dem Ende der Liste
    reg   [3:0] rn;                               // angesammelte Auffrischungen; bei acht werden acht am Stueck gemacht (TRM S. 24)
    wire        rp = rn >= 4'd8 | fl;
    wire        room;
    reg         rdy;                              // kommt aus dem schnellen Takt
    reg   [5:0] jb;                               // so lange haelt ihn Jerry gegen alle anderen
    wire        free  = rdy & bz == 6'd0 & room;
    wire        jf    = jb == 6'd0;
    reg         iob;                              // Registerzugriff laeuft
    localparam [23:6] CD = 18'h37FFC;
    wire        mio = m_a[23:20] == 4'hF | cd_an & m_a[23:6] == CD;
    wire        lio;                              // wartende Schreibauftraege gehen an Register
    reg         home;                             // der 68000 hat den Bus
    wire        g_ref = free & jf & rp & (~home | op_lock);
    reg   [1:0] iz;                               // freie Takte bis zur Rueckgabe
    reg   [2:0] tk;                               // Uebernahme laeuft
    wire        frei_op = ~home | OPT == 0;
    wire        frei_m  = mi == 2'd3 ? home : ~home;     // Teilnehmer 3 ist der 68000 selbst; er faehrt nur, wenn der Bus bei ihm ist
    reg   [3:0] kb;                               // sein angefangener Zugriff laeuft noch, erst danach beginnt die Uebernahme
    wire        g_op  = free & jf & ~rp & op_req & frei_op;
    wire        g_m   = free & (jf ? ~rp & ~op_req : m_req[0]) & ~op_lock & |m_req & frei_m & ~(mio & (iob & ~m_late | lio & ~(m_we & m_late))) & (m_turn == 2'd0 | m_turn == 2'd1 & bzo | bzo2) & (~zb | mi != 2'd1 | bzo);
    reg         zb;                               // zuletzt fuhr der Blitter: der Wechsel zum Rechenwerk kostet einen Takt (Buch 3.2, bus 138 bis 142)
    reg         bzo, bzo2;                        // schon einen, zwei Takte frei
    reg   [1:0] mi;                               // gewaehlter Teilnehmer
    integer     i;
    always @* begin
        mi = 2'd0;
        for (i = N - 1; i >= 0; i = i - 1) if (m_req[i]) mi = i[1:0];
    end
    wire [23:3] a   = g_op ? op_a : m_a;
    wire        we  = g_op ? op_we : m_we;
    wire        dram = ~a[23] | g_op & a[23:21] == 3'd7;             // der Objektprozessor liest auch aus dem Modul (Buch 5.2), nicht aus Registern
    wire        cdr  = cd_an & ~dram & a[23:6] == CD;
    wire        rom  = ~dram & a[23:20] < 4'hE & ~cdr;
    wire        io   = ~dram & a[23:20] == 4'hF | cdr;                // das Laufwerk kostet so viel wie Jerry (ANNAHME)
    wire        hit = pv & pg == a[23:11];
    reg         rv0;                              // Modul: offene Seite im SDRAM
    reg  [23:11] rpg;
    wire        rhit = rv0 & rpg == a[23:11];
    // Modul: Zugriffe je Auftrag
    wire  [3:0] nb = g_op ? 4'd8 : {3'd0, m_be[7]} + {3'd0, m_be[6]} + {3'd0, m_be[5]} + {3'd0, m_be[4]} + {3'd0, m_be[3]} + {3'd0, m_be[2]} + {3'd0, m_be[1]} + {3'd0, m_be[0]};
    wire  [3:0] nz = romw == 2'd0 ? nb : romw == 2'd1 ? {1'b0, nb[3:1]} + {3'd0, nb[0]} : {2'd0, nb[3:2]} + {3'd0, |nb[1:0]};
    wire  [7:0] rt1 = {4'd0, nz} * {4'd0, romt - {3'd0, g_op}} - (~g_op & mi == 2'd2 & nz != 4'd0 ? {4'd0, nz} - 8'd1 : 8'd0);
    // Blitter: Folgezugriffe einen weniger (Buch 3.3, bus 15); der Objektprozessor zahlt je Wort einen weniger: 20 je Phrase (Buch 5.2)
    wire        one = nb <= 4'd2;
    wire  [3:0] bw  = {|m_be[7:6], |m_be[5:4], |m_be[3:2], |m_be[1:0]};
    wire  [3:0] nw4 = {3'd0, bw[3]} + {3'd0, bw[2]} + {3'd0, bw[1]} + {3'd0, bw[0]};     // Worte
    wire        nl2 = |bw[3:2] & |bw[1:0];        // beide Langworte
    reg   [5:0] occ;                              // so lange belegt der Auftrag den Bus
    always @* begin
        occ = 6'd2; m_due = 6'd5;
        if (dram) begin if (~hit) begin occ = 6'd2 + {3'd0, MISS}; m_due = 6'd7; end end
        else if (rom) begin occ = rt1[5:0]; m_due = rt1[5:0] + 6'd1; end
        else if (io & a[16]) begin m_due = {nw4, 2'd0} + {1'b0, nw4, 1'b0} + 6'd3; occ = mi == 2'd0 ? 6'd10 : m_due - 6'd3; end    // Jerry: 6 je Wort (Buch 4.8, lcopy), er selbst 10 (Buch 14.6, em S31)
        else if (io & we & one & ~m_late & mi != 2'd0) occ = 6'd10;             // Wort in Toms Register (Buch 14.2); Jerry zahlt das nicht (ebenda)
        else if (io & we) occ = nl2 & ~a[15] ? 6'd4 : 6'd2;                     // Toms RAM: 2 je Langwort, am Spiegel 2 je Phrase (lcopy)
        else if (io) occ = nl2 ? 6'd8 : 6'd4;                                   // lesen: 4 je Langwort (lcopy)
    end
    // Jerry haelt den Bus beim Lesen bis nach den Daten: 18 Takte je Langwort (Buch 14, S88). Er selbst darf vorher schon wieder.
    wire  [5:0] jh = we ? (dram ? 6'd8 : occ) : m_due + 6'd3;
    wire        acc = g_ref | g_op | g_m;
    assign op_ack = g_op;
    assign refr   = g_ref | rb & bz != 6'd0;
    assign m_sel  = mi;
    assign m_ack  = g_m ? {{(N-1){1'b0}}, 1'b1} << mi : {N{1'b0}};

    always @(posedge clk) begin
        rdy <= ready; bzo <= bz == 6'd0; bzo2 <= bzo & bz == 6'd0;
        if (bz != 6'd0) bz <= bz - 6'd1;
        if (g_m & mi == 2'd0) jb <= jh - 6'd1; else if (~jf) jb <= jb - 6'd1;
        rt <= rt - 10'd1;
        if (rt == 10'd0) rt <= {refrate, 6'd63};
        rn <= (g_ref ? 4'd0 : rn) + {3'd0, rt == 10'd0 & refrate != 4'd0 & rn != 4'd15};
        olk <= op_lock; if (olk & ~op_lock & rn != 4'd0) fl <= 1;
        if (bz == 6'd0) rb <= g_ref;
        if (g_ref) begin fl <= 0; pv <= 0; rv0 <= 0; bz <= {2'd0, rn} * {3'd0, op_lock ? REFC : REFH} - 6'd1; end   // ausserhalb der Liste dauert jedes laenger (abgeleitet, s84c)
        if (g_op | g_m) begin
            bz <= occ - 6'd1; zb <= g_m & mi == 2'd2;
            if (dram) begin pv <= 1; pg <= a[23:11]; end
            if (rom) begin rv0 <= 1; rpg <= a[23:11]; end
        end
        // Rueckgabe an den 68000 und Uebernahme
        if (g_op | g_m & mi != 2'd3) begin home <= 0; iz <= RUECK; end
        else if (g_m) home <= 1;
        else if (g_ref) home <= ~op_lock;           // auch das Auffrischen holt sich den Bus und gibt ihn zurueck (abgeleitet)
        else if (bz == 6'd0 & jf & ~rp & ~op_lock & ~op_req & ~|m_req[2:0] & ~m_keep) begin if (iz == 2'd0) home <= 1; else iz <= iz - 2'd1; end
        if (g_m & mi == 2'd3) kb <= KH + (dram & ~hit ? 4'd4 : 4'd0); else if (kb != 4'd0) kb <= kb - 4'd1;
        if (home & kb == 4'd0 & (rp | op_req | |m_req & mi != 2'd3)) begin
            if (tk == TAKE - 3'd1) begin home <= 0; iz <= RUECK; tk <= 0; end else tk <= tk + 3'd1;
        end else tk <= 0;
        if (reset) begin home <= 1; iz <= 0; tk <= 0; rv0 <= 0; bz <= 0; jb <= 0; kb <= 0; pv <= 0; rt <= 10'd63; rn <= 0; fl <= 0; olk <= 0; end
    end

    // ---------------------------------------------------------------- Schlange zum SDRAM, drei Auftraege
    // {op, dv, hit, ref, we, mi, a, be, d}
    localparam W = 101;
    reg   [1:0] qn;
    reg [W-1:0] q0, q1, q2;
    reg   [5:0] xb;                               // Takte, bis der SDRAM den naechsten Auftrag nimmt
    // Schreibauftraege, deren Daten noch fehlen (Blitter), warten in einer eigenen Schlange. Andere duerfen sie ueberholen, ausser
    // auf dieselbe Phrase. Jeder Eintrag merkt sich, wie viele aeltere in der anderen Schlange noch vor ihm sind.
    reg   [2:0] ln;
    reg [28:0]  l0, l1, l2, l3;                       // {a, be}
    reg   [1:0] lv0, lv1, lv2, lv3;                // aeltere Auftraege in der Hauptschlange
    reg   [2:0] v0, v1, v2;                       // aeltere wartende Schreibauftraege
    assign room = qn != 2'd3 & ln != 3'd4;                    // Z-Test ohne DSTEN: zwei Durchgaenge zu je zwei Auftraegen offen
    function [1:0] mn(input [1:0] x, input y); mn = x - {1'b0, y & x != 2'd0}; endfunction
    function [2:0] mn3(input [2:0] x, input y); mn3 = x - {2'd0, y & x != 3'd0}; endfunction
    wire         la = g_m & we & m_late;
    wire         l0r = l0[28] & l0[27:25] < 3'd6 & romfrei;             // geht in den Modulspeicher
    wire         l0i = l0[28] & ~l0r;                                   // geht an Register oder ins Leere
    assign       lio = ln != 3'd0 & l0i;
    wire         qa = g_ref | (g_op | g_m & (dram | rom & (~we | romfrei))) & ~la;  // geht an den SDRAM
    wire         lgo = ln != 3'd0 & l_dv & (l0i ? iofrei : lv0 == 2'd0 & xb == 6'd0 & (~go | ln == 3'd4));       // Lesen geht vor, sonst kommen die Werte in Schueben
    wire [W-1:0] nw = {rom, g_op, ~(g_op & op_we), dram ? hit : rhit, g_ref, we & ~g_ref, mi, g_ref ? {17'd0, rn} : a, g_op ? 8'hFF : m_be, m_d};
    wire        e_v = qn != 2'd0 | qa;           // vorderster Auftrag, auch der gerade angenommene
    wire [W-1:0] e  = qn != 2'd0 ? q0 : nw;
    wire  [2:0] ev  = qn != 2'd0 ? v0 : ln;
    wire        zus = ev != 3'd0 & (e[96] | (~e[100] | romfrei) & (e[89:72] == l0[25:8] | ev >= 3'd2 & e[89:72] == l1[25:8] | ev >= 3'd3 & e[89:72] == l2[25:8] | ev[2] & e[89:72] == l3[25:8]));
    wire        go1 = e_v & xb == 6'd0 & ~zus & (e[98] | op_dv);
    wire        go  = go1 & ~(ln == 3'd4 & ~l0i & l_dv & lv0 == 2'd0);
    wire        rd  = go & ~e[95] & ~e[96];
    wire  [2:0] vn = ln - {2'd0, lgo};            // so viele wartende Schreibauftraege sind aelter als ein neuer Auftrag
    reg   [3:0] rv;                               // Lesen unterwegs; rv[0]: Daten werden uebernommen
    reg   [2:0] r0, r1, r2, r3;                   // {op, Teilnehmer}
    reg         rq;
    reg   [2:0] rm;
    // offene Seite am SDRAM, durch das Ueberholen eine andere als in Jaguar-Zeit
    reg         sdv, srv;
    reg [23:11] sdp, srp;
    wire        wh  = ~e[96] & (e[100] ? srv & srp == e[92:80] : sdv & sdp[20:11] == e[89:80]);      // am SDRAM liegt der Spiegel ab $200000 auf derselben Seite
    wire        lh  = l0r ? srv & srp == l0[28:16] : sdv & sdp[20:11] == l0[25:16];
    // Bank des Moduls; am SDRAM liegt Bank 0 bis 5 bei 8 bis D, damit sich ohne Umschalten nichts aendert
    function [3:0] bk(input [2:0] f); reg [3:0] n; begin n = bank[{f, 2'b00} +: 4]; bk = {~n[3], n[2:0]}; end endfunction
    wire  [5:0] xr  = {e[75:72], 2'd0};           // 4 n Takte fuer n Auffrischungen (je zwei am Chip zu 75 ns)
    assign op_dack   = go & e[99] & e[95];
    assign l_dack    = lgo;
    assign l_still   = ~lio & ~iob;
    assign op_rvalid = rq & rm[2];
    assign m_rvalid  = rq & ~rm[2] ? {{(N-1){1'b0}}, 1'b1} << rm[1:0] : ior ? {{(N-1){1'b0}}, 1'b1} << iom : {N{1'b0}};

    // ---------------------------------------------------------------- Register: die Worte eines Auftrags nacheinander
    reg         iow, iov, ior;
    reg   [2:0] ioc;                              // Takte seit dem Auftrag
    reg   [1:0] iom, iol;
    reg   [3:0] iob4;                             // Worte, die noch fehlen
    reg [16:3]  ioa;
    reg [63:0]  iod, ioq;
    wire        iofin = ioc >= 3'd3 & iob4 == 4'd0 & ~iov & ~rv[0];                      // rdata nicht zugleich mit dem SDRAM belegen
    wire        iolw  = iow & (iob4 & (iob4 - 4'd1)) == 4'd0;                            // letztes Wort geht hinaus
    wire        iofrei = ~iob | iolw;
    wire  [1:0] ion = iob4[3] ? 2'd0 : iob4[2] ? 2'd1 : iob4[1] ? 2'd2 : 2'd3;
    always @* begin
        io_e = iob & |iob4; io_cd = iocd; io_we = iow; io_a = {ioa, ion};
        io_d = ion == 2'd0 ? iod[63:48] : ion == 2'd1 ? iod[47:32] : ion == 2'd2 ? iod[31:16] : iod[15:0];
    end
    // Kommt ein Langwort in einem Auftrag (Blitter, Tom), geht es am Stueck hinein. Schreiben Jerry oder der 68000 zwei einzelne Worte, wird das obere
    // aufgehoben, bis das untere kommt, je eines fuer Tom und Jerry; Auftraege dazwischen stoeren es nicht (ANNAHME; Fjord, Tom-RAM neben dem Blitter)
    reg         iocd;
    reg   [1:0] iog;                              // Auftrag hat beide Worte des ersten, zweiten Langworts
    reg  [15:0] oben0, oben1;
    assign io_h = (io_a[2] ? iog[0] : iog[1]) ? (io_a[2] ? iod[31:16] : iod[63:48]) : io_a[16] ? oben1 : oben0;
    always @(posedge clk) if (io_e & io_we & ~io_a[1] & ~(io_a[2] ? iog[0] : iog[1])) begin if (io_a[16]) oben1 <= io_d; else oben0 <= io_d; end
    always @(posedge clk) begin
        ior <= 0; iov <= io_e & ~io_we; iol <= ion;
        if (iov) case (iol)
            2'd0: ioq[63:48] <= io_q; 2'd1: ioq[47:32] <= io_q; 2'd2: ioq[31:16] <= io_q; default: ioq[15:0] <= io_q;
        endcase
        if (iob) begin
            iob4[2'd3 - ion] <= 0; if (~ioc[2]) ioc <= ioc + 3'd1;
            if (iow ? iolw : iofin) begin iob <= 0; ior <= ~iow; end
        end
        if (lgo & l0i) begin
            iob <= 1; iow <= 1; ioc <= 3'd1; iocd <= 0; ioa <= l0[21:8]; iod <= l_d;
            iog <= {|l0[7:6] & |l0[5:4], |l0[3:2] & |l0[1:0]};
            iob4 <= l0[28:25] == 4'hF ? {|l0[7:6], |l0[5:4], |l0[3:2], |l0[1:0]} : 4'd0;
        end else if (g_m & ~la & ~dram & ~(rom & (~we | romfrei))) begin
            iob <= 1; iow <= we; ioc <= 3'd1; iom <= mi; iocd <= cdr; ioa <= a[16:3]; iod <= m_d;
            iog <= {bw[3] & bw[2], bw[1] & bw[0]};
            iob4 <= io ? {|m_be[7:6], |m_be[5:4], |m_be[3:2], |m_be[1:0]} : 4'd0;
        end
        if (reset) begin iob <= 0; iov <= 0; ior <= 0; end
    end

    always @(posedge clk) begin
        if (xb != 6'd0) xb <= xb - 6'd1;
        if (go) begin
            c_tgl <= ~c_tgl; c_ref <= e[96]; c_we <= e[95] & (~e[100] | romfrei); c_rom <= e[100] & ~e[96]; c_a <= {e[100] ? bk(e[91:89]) : e[92:89], e[88:72]}; c_be <= e[71:64]; c_hit <= wh;
            c_d <= e[99] ? op_d : e[63:0];
            xb <= e[96] ? xr - 6'd1 : wh ? 6'd1 : 6'd3;
        end
        if (lgo & ~l0i) begin
            c_tgl <= ~c_tgl; c_ref <= 0; c_we <= 1; c_rom <= l0r; c_a <= {l0r ? bk(l0[27:25]) : l0[28:25], l0[24:8]}; c_be <= l0[7:0]; c_hit <= lh; c_d <= l_d; xb <= lh ? 6'd1 : 6'd3;
            if (l0r) begin srv <= 1; srp <= l0[28:16]; end else begin sdv <= 1; sdp <= l0[28:16]; end
        end
        if (go) begin
            if (e[96]) begin sdv <= 0; srv <= 0; end
            else if (e[100]) begin srv <= 1; srp <= e[92:80]; end
            else begin sdv <= 1; sdp <= e[92:80]; end
        end
        if (bank_neu) srv <= 0;                                          // andere Bank, andere Seite
        // Schlange der wartenden Schreibauftraege und die Zaehler der aelteren
        if (lgo) begin l0 <= l1; l1 <= l2; l2 <= l3; end
        if (lgo) begin lv0 <= mn(lv1, go); lv1 <= mn(lv2, go); lv2 <= mn(lv3, go); end
        else begin lv0 <= mn(lv0, go); lv1 <= mn(lv1, go); lv2 <= mn(lv2, go); lv3 <= mn(lv3, go); end
        if (la) case (vn)
            3'd0: begin l0 <= {a, m_be}; lv0 <= mn(qn, go); end
            3'd1: begin l1 <= {a, m_be}; lv1 <= mn(qn, go); end
            3'd2: begin l2 <= {a, m_be}; lv2 <= mn(qn, go); end
            default: begin l3 <= {a, m_be}; lv3 <= mn(qn, go); end
        endcase
        ln <= vn + {2'd0, la};
        if (go) begin v0 <= qn > 2'd1 ? mn3(v1, lgo) : vn; v1 <= qn > 2'd2 ? mn3(v2, lgo) : vn; v2 <= vn; end
        else begin
            v0 <= qn == 2'd0 ? vn : mn3(v0, lgo);
            v1 <= qn <= 2'd1 ? vn : mn3(v1, lgo);
            v2 <= qn <= 2'd2 ? vn : mn3(v2, lgo);
        end
        case ({qa, go})
            2'b10: begin
                if (qn == 2'd0) q0 <= nw; else if (qn == 2'd1) q1 <= nw; else q2 <= nw;
                qn <= qn + 2'd1;
            end
            2'b01: begin q0 <= q1; q1 <= q2; qn <= qn - 2'd1; end
            2'b11: if (qn != 2'd0) begin
                q0 <= qn == 2'd1 ? nw : q1;
                q1 <= qn == 2'd2 ? nw : q2;
                q2 <= nw;
            end
            default: ;
        endcase
        // Auftrag gilt ab der naechsten Flanke: Treffer 3, neue Seite 4 Takte danach uebernehmen
        rv <= {1'b0, rv[3:1]}; r0 <= r1; r1 <= r2; r2 <= r3;
        if (rd) begin
            if (wh) begin rv[2] <= 1; r2 <= {e[99], e[94:93]}; end
            else    begin rv[3] <= 1; r3 <= {e[99], e[94:93]}; end
        end
        rq <= rv[0]; rm <= r0;
        if (rv[0]) rdata <= s_rdata; else if (iob & ~iow & iofin) rdata <= ioq;
        if (reset) begin qn <= 0; ln <= 0; sdv <= 0; srv <= 0; xb <= 0; rv <= 0; rq <= 0; c_tgl <= 0; c_ref <= 0; c_we <= 0; end
    end
endmodule
