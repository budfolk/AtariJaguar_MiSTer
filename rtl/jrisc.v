// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// JRISC-Rechenwerk: Toms GPU (DSP = 0) und Jerrys DSP (DSP = 1). Quelle jeder Regel: docs/ORIGIN.md.
//
// Ein Takt des Jaguars ist ein clk mit ce = 1; alle Register haengen an ce.
// Ein Befehl wird in Takt t ausgegeben (liest Register), rechnet in t+1 und schreibt in t+2; move und moveq schreiben
// schon in t+1. Lokales RAM: Adresse in t+1, Wert und Schreiben in t+2.
module jrisc #(
    parameter DSP = 0,
    parameter RAMAW = 10,                     // lokales RAM in Langworten (Zweierpotenz)
    parameter MIX = 13,                       // TRM-Fehler 13: so viele untere Bits bleiben vom Rechenwerk (Buch 2.11)
    parameter XORD = 0,                       // lokaler Speicherzugriff wartet auf ausstehendes Laden: 0 nie, 1 immer, 2 nur Speichern
    parameter HOLD = 5,                       // siehe m_hold
    parameter [23:0] REGS = 24'hF02100,
    parameter [23:0] RAM  = 24'hF03000
)(
    input             clk, ce, reset,
    // Zugriff anderer Busteilnehmer auf Register und lokales RAM (Langworte), Daten im Takt nach s_ack
    input             s_req, s_we,
    input      [15:2] s_addr,
    input      [31:0] s_wdata,
    output            s_ack,
    output     [31:0] s_rdata,
    // externer Bus: Auftrag steht bis x_ack; Lesedaten kommen in Reihenfolge mit x_rvalid (nie in zwei Takten nacheinander)
    output reg        x_req, x_we,
    output reg [23:0] x_addr,
    output reg  [1:0] x_size,                 // 0 Byte, 1 Wort, 2 Langwort, 3 Phrase
    output reg  [7:0] x_be,                   // Bit 7 = Byte 0 der Phrase
    output reg [63:0] x_wdata,
    input             x_ack,
    input             x_acc,                  // Tom: der Bus hat den Auftrag schon angenommen (0, wenn unbekannt); Jerry: ein Speichern laeuft noch
    input             x_rvalid,
    input      [63:0] x_rdata,
    // schnelle Nachbarregister (Tom: Blitter ab $F02200; Jerry: Ton ab $F1A140, Wellentabellen ab $F1D000): Schreiben sofort, Lesedaten im Takt nach io_req
    output            io_req, io_we,
    output     [14:2] io_addr,
    output     [31:0] io_wdata,
    input      [31:0] io_rdata,
    // Unterbrechungen (Impulse von einem Takt; 0 wird auch ueber CTRL Bit 2 ausgeloest)
    input       [5:0] irq,
    output reg        cpu_int,
    output            go, dma_en, bus_hog
);
    // ---------------------------------------------------------------- Steuerregister
    reg         rgo, hog, sstep, stepgo;
    reg         fz, fc, fn, imask, regpage, dmaen;
    reg   [5:0] ien, il;
    reg   [4:0] mtxc;
    reg  [15:2] mtxa;
    reg  [31:0] hidata, modmask, bigend;
    reg         divfrac;
    reg  [39:0] acc;
    reg  [23:1] pcr;                          // PC, solange das Werk steht
    assign go = rgo;
    assign dma_en = dmaen;
    assign bus_hog = hog;
    wire bk = regpage & ~imask;

    // ---------------------------------------------------------------- Registerbank, Schreibwuensche
    wire  [5:0] rfa_a, rfb_a;
    wire        rfa_w, rfb_w;
    wire [31:0] rfa_d, rfb_d, rfa_q, rfb_q;
    jrisc_regs regs(.clk(clk), .ce(ce), .aa(rfa_a), .ab(rfb_a), .wa(rfa_w), .wb(rfb_w), .da(rfa_d), .db(rfb_d),
                    .qa(rfa_q), .qb(rfb_q));
    reg         fa_v, fb_v;                   // Wert wurde beim Lesen gerade geschrieben: durchreichen
    reg  [31:0] fw_d;
    wire [31:0] opa = fa_v ? fw_d : rfa_q;
    wire [31:0] opb = fb_v ? fw_d : rfb_q;

    // 1: move-Klasse (Takt t+1)
    reg         mv_v, mv_i;
    reg   [5:0] mv_r;
    reg  [31:0] mv_d;
    wire [31:0] w1_d = mv_i ? mv_d : opa;
    // 2: Rechenwerk (t+2) oder movei (letztes Wort)
    reg         al_v;
    reg   [5:0] al_r;
    reg  [31:0] al_q;
    wire        mi_w;
    reg   [5:0] mi_r;
    wire [31:0] mi_d;
    wire        w2_v = al_v | mi_w;
    wire  [5:0] w2_r = al_v ? al_r : mi_r;
    wire [31:0] w2_d = al_v ? al_q : mi_d;
    // 3: lokales Laden
    reg         ld_v, lh_v;                   // frisch vom RAM / aufgehoben
    reg   [1:0] ld_s;
    reg   [5:0] ld_r;
    reg  [31:0] lh_d, cr_q;
    wire [31:0] ram_q;
    reg         lx_v;                         // indiziert geladen: Zugriff schon geschehen, Wert kommt einen Takt spaeter in die Bank
    reg   [1:0] lx_s;
    reg   [5:0] lx_r;
    reg  [31:0] lx_d;
    wire [31:0] ld_d = lh_v ? lh_d : ld_s == 2'd0 ? ram_q : ld_s == 2'd1 ? cr_q : ld_s == 2'd2 ? io_rdata : lx_d;
    wire        w3_v = ld_v | lh_v;
    // 4: externes Laden
    reg         xd_v;
    reg   [5:0] xd_r;
    reg  [31:0] xd_d;
    // 5: Quotient
    reg         dv_w;                         // Ergebnis noch nicht geschrieben
    reg         dv_p;                         // Register gesperrt (ein Bit je Register: ein spaeteres Laden hebt es auf, ANNAHME nach dem eigenen Emulator)
    reg   [5:0] dv_r;
    wire        dv_busy, dv_done;
    wire [31:0] dv_q, dv_rem;
    wire        w5_v = dv_w & ~dv_busy & ~dv_start;

    // hoechstens zwei je Takt, Vorrang in dieser Reihenfolge
    wire [1:0] n12  = {1'b0, mv_v} + {1'b0, w2_v};
    wire       g3   = w3_v & ~n12[1];
    wire [1:0] n3   = n12 + {1'b0, g3};
    wire       g4   = xd_v & ~n3[1];
    wire [1:0] n4   = n3 + {1'b0, g4};
    wire       g5   = w5_v & ~n4[1];
    wire [1:0] nw   = n4 + {1'b0, g5};
    // Platz P: erster Wunsch, Platz S: zweiter
    wire  [5:0] wp_r = mv_v ? mv_r : w2_v ? w2_r : g3 ? ld_r : g4 ? xd_r : dv_r;
    wire [31:0] wp_d = mv_v ? w1_d : w2_v ? w2_d : g3 ? ld_d : g4 ? xd_d : dv_q;
    wire        s2   = mv_v & w2_v;
    wire        s3   = g3 & (mv_v | w2_v);
    wire        s4   = g4 & (mv_v | w2_v | g3);
    wire  [5:0] ws_r = s2 ? w2_r : s3 ? ld_r : s4 ? xd_r : dv_r;
    wire [31:0] ws_d = s2 ? w2_d : s3 ? ld_d : s4 ? xd_d : dv_q;
    wire        w_one = nw == 2'd1;
    wire        w_two = nw == 2'd2;
    // beide auf dasselbe Register: gemischt (TRM-Fehler 13)
    wire        w_mix = w_two & wp_r == ws_r;
    wire        p_low = mv_v & ~s2;           // move gegen Laden: untere Bits vom move; sonst vom spaeteren Schreiber
    wire [31:0] mixd  = p_low ? {ws_d[31:MIX], wp_d[MIX-1:0]} : {wp_d[31:MIX], ws_d[MIX-1:0]};

    // ---------------------------------------------------------------- Befehlsholer: Schlange von zwei Langworten
    reg  [63:0] q;                            // naechstes Wort oben, dahinter Nullen
    reg   [2:0] qn;
    reg  [23:1] qpc, fpc;                     // Adresse des naechsten Wortes / des naechsten Abrufs
    reg         fi_v, fi_h;                   // Abruf aus dem lokalen RAM kommt an, nur untere Haelfte
    reg         fx_v;                         // Wort von aussen kommt an
    reg  [15:0] fx_d;
    reg         fx_p, fx_k;                   // Abruf aussen unterwegs / verwerfen
    wire [31:0] incw = fx_v ? {fx_d, 16'd0} : fi_h ? {ram_q[15:0], 16'd0} : ram_q;
    wire  [1:0] incn = fx_v ? 2'd1 : fi_v ? (fi_h ? 2'd1 : 2'd2) : 2'd0;
    wire [63:0] cq   = q | (incn == 2'd0 ? 64'd0 : {incw, 32'd0} >> {qn, 4'd0});
    wire  [2:0] cn   = qn + {1'b0, incn};
    wire        take;                         // oberstes Wort verbraucht
    wire        flush;                        // Sprung: Schlange verwerfen
    wire  [2:0] rem  = cn - {2'd0, take};

    // ---------------------------------------------------------------- Befehl an der Ausgabe
    reg  [15:0] ir;
    reg         ir_v, ir_s;                   // gueltig / steht im Verzoegerungsplatz
    reg  [23:1] ir_pc;
    reg   [1:0] mi;                           // movei: 1 unteres, 2 oberes Wort steht in ir
    reg  [15:0] mi_l;
    reg         sx;                           // zweiter Takt eines indizierten Speicherns: Datenregister lesen
    reg   [5:0] sx_r;
    reg         mlk;                          // nach imultn/imacn: keine Unterbrechung
    // Unterbrechung: eingeschobene Folge
    reg   [3:0] iq;
    reg   [2:0] iq_n;
    reg  [23:1] iq_pc;
    reg  [15:0] iqw;
    always @* case (iq)
        4'd1: iqw = {6'd7, 5'd4, 5'd31};      // subqt #4,r31
        4'd2: iqw = {6'd51, 5'd0, 5'd30};     // move pc,r30
        4'd3: iqw = {6'd47, 5'd31, 5'd30};    // store r30,(r31)
        4'd4: iqw = {6'd38, 5'd0, 5'd30};     // movei #vektor,r30
        4'd5: iqw = {RAM[15:7], iq_n, 4'd0};
        4'd6: iqw = {8'd0, RAM[23:16]};
        4'd7: iqw = {6'd52, 5'd30, 5'd0};     // jump T,(r30)
        default: iqw = {6'd57, 10'd0};        // nop
    endcase
    wire        inq = iq != 4'd0;
    wire [15:0] iw  = inq ? iqw : ir;
    wire        iwv = inq | ir_v;
    wire  [5:0] op  = iw[15:10];
    wire  [4:0] r1  = iw[9:5], r2 = iw[4:0];

    // Zerlegung
    wire is_idxl = op == 6'd43 || op == 6'd44;
    wire is_ridl = op == 6'd58 || op == 6'd59;
    wire is_idxs = op == 6'd49 || op == 6'd50;
    wire is_rids = op == 6'd60 || op == 6'd61;
    wire is_idx  = is_idxl | is_ridl | is_idxs | is_rids;
    wire is_ldp  = op == 6'd39 || op == 6'd40 || op == 6'd41 || (op == 6'd42 && DSP == 0);
    wire is_stp  = op == 6'd45 || op == 6'd46 || op == 6'd47 || (op == 6'd48 && DSP == 0);
    wire is_mem  = is_idx | is_ldp | is_stp;
    wire is_mv   = op == 6'd34;
    wire is_mq   = op == 6'd35;
    wire is_ta   = op == 6'd36;
    wire is_fa   = op == 6'd37;
    wire is_mi   = op == 6'd38;
    wire is_mpc  = op == 6'd51;
    wire is_jmp  = op == 6'd52;
    wire is_jr   = op == 6'd53;
    wire is_mm   = op == 6'd54;
    wire is_div  = op == 6'd21;
    wire is_nop  = op == 6'd57;
    wire is_alu  = !(is_mem | is_mv | is_mq | is_ta | is_fa | is_mi | is_mpc | is_jmp | is_jr | is_mm | is_div | is_nop);
    wire alu_w   = is_alu && op != 6'd13 && op != 6'd18 && op != 6'd20 && op != 6'd30 && op != 6'd31;
    wire alu_two = op == 6'd0 || op == 6'd1 || op == 6'd4 || op == 6'd5 || op == 6'd9 || op == 6'd10 || op == 6'd11 ||
                   op == 6'd16 || op == 6'd17 || op == 6'd18 || op == 6'd20 || op == 6'd23 || op == 6'd26 ||
                   op == 6'd28 || op == 6'd30;
    wire alu_a   = op == 6'd55 || op == 6'd56;           // mtoi, normi: nur Rs
    wire alu_0   = op == 6'd19;                          // resmac
    // Register an den Anschluessen; ph: Anschluss belegt, aber kein Wert gebraucht
    wire useA = is_alu ? (alu_two | alu_a) : (is_mv | is_ta | is_fa | is_div | is_ldp | is_stp | is_ridl | is_rids | is_jmp);
    wire useB = is_alu ? !(alu_a | alu_0) : (is_div | is_stp | is_idx);
    wire phB  = is_mv | is_ta | is_fa;
    wire b15  = op == 6'd44 || op == 6'd50 || op == 6'd59 || op == 6'd61;
    wire [5:0] ra = {bk ^ is_fa, r1};
    wire [5:0] rb = {bk ^ is_ta, is_idx ? {4'b0111, b15} : r2};
    wire flagr = op == 6'd1 || op == 6'd5 || ((is_jmp | is_jr) & r2[3:0] != 4'd0);

    // ---------------------------------------------------------------- Rechenstufe (t+1)
    reg         e_v, e_w, e_mm, e_mh;         // e_mm: Glied eines mmult, e_mh: obere Haelfte des Vektorwerts
    reg   [5:0] e_op, e_r;
    reg   [4:0] e_i;
    wire [31:0] ea = e_mm ? {16'd0, ram_q[15:0]} : opa;
    wire [31:0] eb = e_mm ? {16'd0, e_mh ? opa[31:16] : opa[15:0]} : opb;
    wire [31:0] alu_y;
    wire        alu_z, alu_c, alu_n, alu_sf;
    wire [39:0] alu_mac;
    jrisc_alu #(.DSP(DSP)) alu(.op(e_op), .i(e_i), .a(ea), .b(eb), .cin(fc), .acc(acc), .modmask(modmask), .y(alu_y),
                  .z(alu_z), .n(alu_n), .c(alu_c), .setf(alu_sf), .mac(alu_mac));
    wire e_sf = e_v & ~e_mm & alu_sf;

    // ---------------------------------------------------------------- Dividierwerk
    reg  dv_start;
    jrisc_div div(.clk(clk), .ce(ce), .reset(reset), .start(dv_start), .frac(divfrac), .num(opb), .den(opa),
                  .busy(dv_busy), .done(dv_done), .q(dv_q), .remain(dv_rem));

    // ---------------------------------------------------------------- Speicherstufe
    reg         m_v, m_1, m_st, m_ix, m_ri, m_pl, m_dn;  // m_1: erster Takt, m_pl: einfach adressiert, m_dn: Daten fehlen noch
    reg   [1:0] m_sz, m_d;
    reg   [5:0] m_r;
    reg   [4:0] m_n;
    reg  [23:0] m_a;
    reg  [31:0] m_w;
    reg         m_p2;                         // zweite Haelfte einer Phrase ins lokale RAM
    reg         sxd;                          // Datenwert des indizierten Speicherns liegt an
    wire [23:0] adr = !m_1 ? m_a : m_ix ? opb[23:0] + (m_ri ? opa[23:0] : {17'd0, m_n == 5'd0, m_n, 2'b00}) : opa[23:0];
    wire [31:0] mwd = (m_1 & ~m_ix) ? opb : m_w;
    wire        mir = adr[23:16] == RAM[23:16] && adr[15] && DSP == 0;        // Schreibspiegel +$8000
    wire [23:0] la  = mir ? {adr[23:16], 1'b0, adr[14:0]} : adr;
    wire        a_ram = la[23:12] - RAM[23:12] < (1 << (RAMAW - 10)) && la[23:16] == RAM[23:16];
    wire        a_reg = la[23:8] == REGS[23:8] & (DSP == 0 | la[7:6] == 2'd0);
    wire        a_io  = DSP == 0 ? la[23:8] == REGS[23:8] + 16'd1 : la[23:6] == REGS[23:6] + 18'd1 | la[23:12] == RAM[23:12] + 12'd2;
    wire        a_loc = a_ram | a_reg | a_io;
    // Indiziertes Laden greift einen Takt vor dem Ende seiner Rechnung auf das lokale RAM zu (tests/jaguar/ladzeit.s, ladmove.s)
    wire        m_fr  = m_ix & ~m_st & ~m_1 & m_d == 2'd1 & a_loc;
    wire        m_rdy = m_v & (m_d == 2'd0 | m_fr) & ~m_dn;
    wire        xfree = ~x_req | x_ack;
    reg   [2:0] tn;                           // Lesezugriffe unterwegs
    // Speichern nach aussen wartet auf alle ausstehenden Lesedaten (Messreihen gdram2, gdram3)
    wire        xaus = tn != 3'd0 | x_req & ~x_we;                            // Laden von aussen unterwegs
    // Jerry: ein lokaler Zugriff wartet auf ein laufendes Speichern nach aussen, der Befehlsstrom laeuft weiter (Buch 1.8, 14.2)
    wire        x_st  = DSP != 0 & (x_req & x_we & ~x_ack | x_acc);
    wire        m_run = m_rdy & (a_loc ? ~(a_ram & s_req) & ~s_req & ~x_st & ~(XORD != 0 & xaus & (XORD == 1 | m_st)) : xfree & (m_st ? ~xaus : tn < 3'd3));
    // Schreiben auf die Flaggen wird aufgehalten (Zugriff von aussen, laufendes Speichern): der Befehlsstrom wartet mit, sonst liest das
    // Sprungziel am Ende einer Unterbrechung noch die falsche Registerbank (ANNAHME; Fjord, LABBUCH 37). Der eine Befehl direkt hinter dem
    // Speichern laeuft wie ohne Aufenthalt weiter: Er liest noch die alte Bank (store, jump, nop in Wolfenstein; tests/jaguar/divirq.s, LABBUCH 44)
    wire        m_fl  = m_rdy & m_st & a_reg & la[5:2] == 4'd0 & ~m_run;
    reg         m_fn;
    wire        m_pm  = m_st & m_sz == 2'd3 & mir & a_ram;                    // storep auf den Spiegel: zwei Langworte
    wire        m_end = m_run & (~m_pm | m_p2);

    // Lesezugriffe unterwegs: Zettel in Reihenfolge {Abruf, Groesse, Adresse, Register}
    reg  [11:0] t0, t1, t2;
    reg  [11:0] xt;                           // Zettel des anstehenden Auftrags
    reg         x_pl;                         // anstehendes Speichern war einfach adressiert
    reg         x_ix;                         // anstehender Auftrag war indiziert
    reg   [2:0] m_hold;                       // indiziert nach aussen: Speicherwerk danach noch belegt (Buch 1.7, 1.8)
    function hit(input [11:0] t, input v, input [5:0] r);
        hit = v & ~t[11] & t[5:0] == r;
    endfunction

    // ---------------------------------------------------------------- mmult
    reg   [4:0] mm;                           // 0 aus, sonst Glieder + 1 noch auszugeben (1: resmac)
    reg         mm_h, mm_f;                   // Haelfte, erstes Glied
    reg   [4:0] mm_r;
    reg   [4:0] mm_t;
    reg  [15:2] mm_s;

    // ---------------------------------------------------------------- Ausgabe
    function pend1(input v, input [5:0] a, input [5:0] r);
        pend1 = v & a == r;
    endfunction
    // Sperre: Register wartet auf einen Wert, der in diesem Takt noch nicht geschrieben wird
    wire pA = pend1(e_v & e_w, e_r, ra) | pend1(m_v, m_r, ra) | pend1(lx_v, lx_r, ra) | pend1(w3_v & ~g3, ld_r, ra) | pend1(xd_v & ~g4, xd_r, ra) |
              pend1(dv_p & ~g5, dv_r, ra) | hit(t0, tn > 3'd0, ra) | hit(t1, tn > 3'd1, ra) | hit(t2, tn > 3'd2, ra) |
              hit(xt, x_req & ~x_we, ra);
    wire pB = pend1(e_v & e_w, e_r, rb) | pend1(m_v, m_r, rb) | pend1(lx_v, lx_r, rb) | pend1(w3_v & ~g3, ld_r, rb) | pend1(xd_v & ~g4, xd_r, rb) |
              pend1(dv_p & ~g5, dv_r, rb) | hit(t0, tn > 3'd0, rb) | hit(t1, tn > 3'd1, rb) | hit(t2, tn > 3'd2, rb) |
              hit(xt, x_req & ~x_we, rb);
    wire mA = w_one & wp_r == ra & useA;        // Wert wird gerade geschrieben: durchreichen
    wire mB = w_one & wp_r == rb & (useB | phB);         // auch das Ziel eines move zaehlt (Buch 2, 64 Bit schieben)
    wire two = useA & (useB | phB);
    // indiziertes Speichern mit fester Zahl: das Zahlenfeld wird wie ein Register geprueft (Buch 14.6, em S99)
    wire chkA = useA | is_idxs | is_idxl;
    wire st_port = w_two | (two & w_one & ~mA & ~mB);
    // auf ein von aussen kommendes Datenwort wartet auch das indizierte Speichern (Buch 14.6, cc S53)
    wire [5:0] rx = {bk, r2};
    wire pX = (is_idxs | is_rids) & XORD != 0 & (hit(t0, tn > 3'd0, rx) | hit(t1, tn > 3'd1, rx) | hit(t2, tn > 3'd2, rx) | hit(xt, x_req & ~x_we, rx) |
              pend1(m_v & ~m_st & ~a_loc, m_r, rx) | pend1(xd_v & ~g4, xd_r, rx));
    wire st_reg  = (chkA & pA) | (useB & pB) | pX;
    wire st_flag = flagr & e_sf;
    wire st_mem  = is_mem & (m_v | lx_v | w3_v & ~g3 | (DSP == 0 & x_req & x_ix & ~x_acc) | m_hold != 3'd0);
    wire st_div  = is_div & (dv_start | dv_busy | (dv_w & ~g5));
    // einfacher Zugriff nach aussen, der nicht losgehen kann, haelt den Befehlsstrom, danach noch einen Takt
    reg         xsh;
    wire xwt     = m_v & m_pl & ~m_1 & (DSP ? a_loc & x_st : ~a_loc);      // Jerry: ein lokaler Zugriff hinter einem Speichern nach aussen
    wire st_xst  = xwt | xsh;
    wire quiet   = mi == 2'd0 & ~sx & mm == 5'd0;
    wire canrun  = rgo & (~sstep | stepgo);
    wire irqrdy  = (il & ien) != 6'd0 & ~imask | iqp;
    // Steht der naechste Befehl an einem Laden oder am Bus, wartet auch die Unterbrechung, IMASK bleibt 0 (gemessen, neustart.s Lage 2)
    wire st_lang = st_reg | st_mem | st_xst;
    wire irqgo   = canrun & quiet & ~inq & ir_v & ~ir_s & ~mlk & irqrdy & ~st_port & ~st_lang;
    // Loescht jemand von aussen IMASK, waehrend das Unterbrechungsprogramm auf einen Ladewert wartet, ist die naechste Unterbrechung schon vorgemerkt: IMASK bleibt 1,
    // sie kommt auch nach Anhalten und Neustart und kehrt an die alte Stelle zurueck (gemessen, neustart.s Lage 1). Steht es an einem Zugriff, der nicht losgehen kann, wird IMASK einfach 0 (Lage 4)
    reg          iqp;
    wire [5:0] il_n = il & ~{c_d[17], c_d[13:9]} & {DSP ? c_d[16] : 1'b0, c_d[8:4]};
    wire iqv     = c_we & c_a == 4'd0 & ~c_d[3] & s_req & imask & canrun & ~inq & ir_v & st_reg & ~st_mem & ~st_xst & il_n != 6'd0;
    wire issue   = canrun & quiet & iwv & ~irqgo & ~st_port & ~st_reg & ~st_flag & ~st_mem & ~st_div & ~st_xst & ~(m_fl & ~m_1) & ~m_fn;

    // movei: beide Zahlworte laufen durch ir
    wire mi_go = mi != 2'd0 & iwv & ~w_two;
    assign mi_w = mi == 2'd2 & iwv;
    assign mi_d = {iw, mi_l};
    // zweiter Takt des indizierten Speicherns
    wire sx_go = sx & ~w_two;
    // Glieder des mmult: jedes braucht die Registerbank fuer sich
    wire mm_rd = mm > 5'd1;
    wire mm_go = mm_rd ? nw == 2'd0 & ~s_req : mm == 5'd1 & ~w_two;

    wire used  = issue | mi_go;                          // Wort aus ir verbraucht
    wire adv   = ~inq & (used | ~ir_v);                  // ir nachladen
    assign take = adv & cn != 3'd0 & ~(jp & ~jneed);

    // Sprung
    wire sel   = r2[4] ? fn : fc;
    wire cond  = ~(r2[0] & fz) & ~(r2[1] & ~fz) & ~(r2[2] & sel) & ~(r2[3] & ~sel);
    wire jgo   = issue & (is_jmp | is_jr) & cond;
    reg         jp, jneed, jf;                           // Ziel steht aus / Verzoegerungsplatz fehlt noch / Ziel liegt an opa
    reg   [1:0] jc;
    reg  [23:1] jt;
    wire [23:1] jtn = jf ? opa[23:1] : jt;
    wire        jfin = jp & jc == 2'd0 & ~jneed;
    assign flush = (jgo & (inq | cn != 3'd0)) | (jp & jneed & take);

    // Anschluesse der Registerbank
    wire [5:0] pa = mm_rd ? {~bk, mm_r} : ra;
    wire [5:0] pb = sx ? sx_r : rb;
    wire       wantA = mm_rd | (~sx & (useA & ~mA));
    wire       wantB = ~mm_rd & (sx | (useB & ~mB));
    wire       one_a = w_one & ~wantA & (wantB | mA);    // ein Schreiber: freien Anschluss nehmen
    wire       one_b = w_one & ~one_a;
    assign rfa_w = w_two | one_a;
    assign rfb_w = (w_two & ~w_mix) | one_b;
    assign rfa_a = rfa_w ? wp_r : pa;
    assign rfb_a = rfb_w ? (w_two ? ws_r : wp_r) : pb;
    assign rfa_d = w_mix ? mixd : wp_d;
    assign rfb_d = w_two ? ws_d : wp_d;

    // ---------------------------------------------------------------- lokales RAM: ein Anschluss
    wire        f_loc = fpc[23:12] - RAM[23:12] < (1 << (RAMAW - 10)) && fpc[23:16] == RAM[23:16];
    wire        f_ok  = rgo & ~flush & ~(jp & ~jneed) & rem <= 3'd2;
    wire        s_ram = s_addr[15:12] - RAM[15:12] < (1 << (RAMAW - 10));
    wire        m_ram = m_run & a_ram;
    // nach jump auf ein ungerades Wort mit indiziertem Speichern im Platz: zwei Takte mehr (gemessen, em S98, S99);
    // die Erklaerung (kein Abruf, solange nur ein halbes Langwort ankommt und das Speichern laeuft) ist ANNAHME
    wire        f_hs  = fi_v & fi_h & m_v & m_st & m_ix;
    // leere Schlange (Sprungziel): der Abruf laesst dem indizierten Laden den Vortritt, sobald es rechnet (gemessen, ladzeit.s)
    wire        f_ix  = m_v & m_1 & m_ix & ~m_st & cn == 3'd0;
    wire        f_go  = f_ok & ~f_hs & ~f_ix & f_loc & ~(s_req & s_ram) & ~m_ram & ~mm_rd;
    wire        fx_go = f_ok & ~f_loc & ~fx_p & xfree & ~(m_rdy & ~a_loc) & rem == 3'd0;
    assign      s_ack = s_req;
    wire [RAMAW-1:0] ram_a = s_req & s_ram ? s_addr[RAMAW+1:2] - RAM[RAMAW+1:2] :
                             m_ram ? {la[RAMAW+1:3] - RAM[RAMAW+1:3], m_pm ? m_p2 : la[2]} :
                             mm_rd ? {{(RAMAW-9){1'b0}}, mtxa[11:2]} :       // nur die ersten 4 KB (TRM, Fehlerliste Jerry, Nr. 6)
                             fpc[RAMAW+1:2] - RAM[RAMAW+1:2];
    wire        ram_we = s_req & s_ram ? s_we : m_ram & m_st;
    wire [31:0] ram_d  = s_req & s_ram ? s_wdata : (m_pm & ~m_p2) ? hidata : m_sz == 2'd0 ? {24'd0, mwd[7:0]} :
                         m_sz == 2'd1 ? {16'd0, mwd[15:0]} : mwd;
    jrisc_ram #(.AW(RAMAW)) ram(.clk(clk), .ce(ce), .a(ram_a), .we(ram_we), .d(ram_d), .q(ram_q));

    // Steuerregister: Zugriff von innen (m_run) oder aussen (s_req)
    wire        c_sel = s_req ? ~s_ram : m_run & a_reg;
    wire        c_we  = c_sel & (s_req ? s_we : m_st);
    wire  [5:2] c_a   = s_req ? s_addr[5:2] : la[5:2];
    wire [31:0] c_d   = s_req ? s_wdata : mwd;
    reg  [31:0] c_q;
    always @* case (c_a)
        4'd0: c_q = {15'd0, ien[5], dmaen, regpage, 5'd0, ien[4:0], imask, fn, fc, fz};
        4'd1: c_q = DSP ? 32'd0 : {27'd0, mtxc};      // Jerry: beide lesen 0 (jirq.s)
        4'd2: c_q = DSP ? 32'd0 : {REGS[23:16], 8'd0, 16'd0} | {16'd0, mtxa, 2'd0};
        4'd4: c_q = {8'd0, rgo ? ir_pc : pcr, 1'b0};
        4'd5: c_q = {15'd0, il[5], 4'd2, hog, il[4:0], 2'd0, sstep, 2'd0, rgo};
        4'd6: c_q = DSP ? 32'd0 : hidata;            // D_MOD liest 0 (jirq.s)
        4'd7: c_q = dv_rem;
        4'd8: c_q = {{24{acc[39]}}, acc[39:32]};
        default: c_q = 32'd0;
    endcase
    reg s_s;
    assign s_rdata = s_s ? ram_q : cr_q;
    assign io_req = m_run & a_io;
    assign io_we = m_st;
    assign io_addr = la[14:2];
    assign io_wdata = mwd;

    // externe Lesedaten einsortieren
    wire  [2:0] xa = t0[8:6];
    wire [63:0] xs = x_rdata << {xa, 3'd0};
    // Langwort auf einer Adresse mit Bit 1 (gemessen, krumm.s und s74): unten das Wort an dieser Adresse. Oben bei Jerry dasselbe,
    // bei Tom der Rest des vorigen Zugriffs (obere Haelfte des Langworts; fremde Zugriffe dazwischen sind nicht nachgebildet)
    reg  [15:0] ho;
    wire [31:0] xg = xa[2] | t0[10:9] == 2'd3 ? x_rdata[31:0] : x_rdata[63:32];
    wire [31:0] xl = xa[1] ? {DSP != 0 ? xs[63:48] : ho, xs[63:48]} : xg;
    wire [31:0] xv = t0[10:9] == 2'd0 ? {24'd0, xs[63:56]} : t0[10:9] == 2'd1 ? {16'd0, xs[63:48]} :
                     t0[10:9] == 2'd2 ? xl : x_rdata[31:0];
    wire        xpush = x_req & x_ack & ~x_we;
    wire  [2:0] tnp = tn - {2'd0, x_rvalid};
    wire  [7:0] bes = m_sz == 2'd0 ? 8'h80 : m_sz == 2'd1 ? 8'hC0 : m_sz == 2'd2 ? 8'hF0 : 8'hFF;

    wire [5:0] irq_in = irq | {5'd0, c_we & c_a == 4'd5 & c_d[2]};
    integer k;

    always @(posedge clk)
        if (reset) begin
            iqp <= 0; rgo <= 0; hog <= 0; sstep <= 0; stepgo <= 0; fz <= 0; fc <= 0; fn <= 0; imask <= 0; regpage <= 0; dmaen <= 0;
            ien <= 0; il <= 0; mtxc <= 0; mtxa <= RAM[15:2]; hidata <= 0; modmask <= 0; bigend <= 0; divfrac <= 0; acc <= 0;
            pcr <= RAM[23:1]; cpu_int <= 0;
            mv_v <= 0; al_v <= 0; ld_v <= 0; lh_v <= 0; lx_v <= 0; m_fn <= 0; xd_v <= 0; dv_w <= 0; dv_p <= 0; dv_start <= 0; e_v <= 0; m_v <= 0; m_p2 <= 0;
            fa_v <= 0; fb_v <= 0; q <= 0; qn <= 0; fi_v <= 0; fx_v <= 0; fx_p <= 0; fx_k <= 0; ir_v <= 0; ir_s <= 0; mi <= 0;
            sx <= 0; sxd <= 0; mlk <= 0; iq <= 0; mm <= 0; jp <= 0; jneed <= 0; jc <= 0; x_req <= 0; x_we <= 0; tn <= 0;
            m_dn <= 0; e_mm <= 0; m_hold <= 0; x_ix <= 0; x_pl <= 0; xsh <= 0;
        end else if (ce) begin
            cpu_int <= 0;
            stepgo <= stepgo & ~issue;

            // ---- Schreiben, Durchreichen
            fw_d <= wp_d;
            fa_v <= mA;
            fb_v <= sx ? w_one & wp_r == sx_r : mB;
            mv_v <= 0;
            al_v <= 0;
            ld_v <= 0; lx_v <= 0;
            if (lx_v) begin ld_v <= 1; ld_r <= lx_r; ld_s <= 2'd3; lx_d <= lx_s == 2'd0 ? ram_q : lx_s == 2'd1 ? cr_q : io_rdata; end
            if (w3_v & ~g3) begin lh_v <= 1; lh_d <= ld_d; end else lh_v <= 0;
            if (g4) xd_v <= 0;
            if (g5) begin dv_w <= 0; dv_p <= 0; end
            if ((g3 & ld_r == dv_r) | (g4 & xd_r == dv_r)) dv_p <= 0;

            // ---- Rechenstufe
            if (e_v) begin
                al_v <= e_w; al_r <= e_r; al_q <= alu_y;
                if (e_sf) begin fz <= alu_z; fc <= alu_c; fn <= alu_n; end
                if (e_op == 6'd18 || e_op == 6'd20) acc <= alu_mac;
            end
            e_v <= 0; e_mm <= 0;
            dv_start <= 0;

            // ---- Speicherstufe
            sxd <= 0; m_fn <= m_fl;
            if (sx_go) begin sx <= 0; sxd <= 1; end
            if (sxd) begin m_w <= opb; m_dn <= 0; end
            if (m_v) begin
                m_1 <= 0;
                if (m_1) begin m_a <= adr; if (~m_ix) m_w <= opb; end
                if (m_d != 2'd0) m_d <= m_d - 2'd1;
                if (m_run) m_p2 <= m_pm & ~m_p2;
                if (m_end) begin
                    m_v <= 0;
                    if (a_loc & ~m_st) begin
                        if (m_fr) begin lx_v <= 1; lx_r <= m_r; lx_s <= a_ram ? 2'd0 : a_reg ? 2'd1 : 2'd2; end
                        else begin ld_v <= 1; ld_r <= m_r; ld_s <= a_ram ? 2'd0 : a_reg ? 2'd1 : 2'd2; end
                    end
                end
            end
            cr_q <= c_q;
            s_s <= s_ram;

            // ---- externer Bus
            if (x_ack) x_req <= 0;
            xsh <= xwt;
            if (x_req & x_ack & x_ix) m_hold <= HOLD[2:0]; else if (m_hold != 3'd0) m_hold <= m_hold - 3'd1;
            if (m_run & ~a_loc) begin
                x_req <= 1; x_we <= m_st; x_addr <= adr; x_size <= m_sz; x_pl <= m_pl; x_ix <= m_ix;
                x_be <= bes >> adr[2:0];
                x_wdata <= m_sz == 2'd0 ? {8{mwd[7:0]}} : m_sz == 2'd1 ? {4{mwd[15:0]}} : m_sz == 2'd2 ? {2{mwd}} : {hidata, mwd};
                xt <= {1'b0, m_sz, adr[2:0], m_r};
                if (m_st) ho <= m_sz == 2'd0 ? {2{mwd[7:0]}} : m_sz == 2'd1 ? mwd[15:0] : mwd[31:16];
            end else if (fx_go) begin
                x_req <= 1; x_we <= 0; x_addr <= {fpc, 1'b0}; x_size <= 2'd1; x_be <= 8'hC0 >> {fpc[2:1], 1'b0}; x_pl <= 0; x_ix <= 0;
                xt <= {1'b1, 2'd1, fpc[2:1], 1'b0, 6'd0};
                fx_p <= 1;
            end
            fx_v <= 0;
            if (x_rvalid) begin
                if (t0[11]) begin fx_p <= 0; fx_k <= 0; fx_v <= ~fx_k; fx_d <= xs[63:48]; end
                else begin xd_v <= 1; xd_r <= t0[5:0]; xd_d <= xv; if (t0[10:9] == 2'd3) hidata <= x_rdata[63:32]; ho <= xg[31:16]; end
                t0 <= t1; t1 <= t2;
            end
            if (xpush) begin
                if (tnp == 3'd0) t0 <= xt; else if (tnp == 3'd1) t1 <= xt; else t2 <= xt;
            end
            tn <= tnp + {2'd0, xpush};

            // ---- mmult
            if (mm_go) begin
                mm <= mm - 5'd1;
                e_v <= 1;
                if (mm_rd) begin
                    e_mm <= 1; e_mh <= mm_h; e_op <= mm_f ? 6'd18 : 6'd20; e_w <= 0;
                    mm_f <= 0; mm_h <= ~mm_h; mm_r <= mm_r + {4'd0, mm_h};
                end else begin
                    e_op <= 6'd19; e_w <= 1; e_r <= {bk, mm_t};
                    if (mtxc[4]) mtxa <= mm_s + 14'd1;   // ANNAHME: naechste Spalte
                end
            end
            // der Matrixzeiger laeuft auch in Wartetakten weiter (Buch 2.3: Registerschreiben verschiebt die Zeile)
            if ((mm_rd & ~s_req) | (canrun & quiet & iwv & is_mm & w_two)) mtxa <= mtxa + (mtxc[4] ? {10'd0, mtxc[3:0]} : 14'd1);

            // ---- Ausgabe
            if (issue) begin
                mlk <= op == 6'd18 || op == 6'd20;
                if (is_alu) begin e_v <= 1; e_op <= op; e_i <= r1; e_w <= alu_w; e_r <= {bk, r2}; end
                if (is_mv | is_fa) begin mv_v <= 1; mv_i <= 0; mv_r <= {bk, r2}; end
                if (is_ta) begin mv_v <= 1; mv_i <= 0; mv_r <= {~bk, r2}; end
                if (is_mq) begin mv_v <= 1; mv_i <= 1; mv_r <= {bk, r2}; mv_d <= {27'd0, r1}; end
                if (is_mpc) begin mv_v <= 1; mv_i <= 1; mv_r <= {bk, r2}; mv_d <= {8'd0, inq ? iq_pc : ir_pc, 1'b0}; end
                if (is_mi) begin mi <= 2'd1; mi_r <= {bk, r2}; end
                if (is_div) begin dv_start <= 1; dv_w <= 1; dv_p <= 1; dv_r <= {bk, r2}; end
                if (is_mem) begin
                    m_v <= 1; m_1 <= 1; m_ix <= is_idx; m_ri <= is_ridl | is_rids; m_n <= r1; m_pl <= ~is_idx;
                    m_st <= is_stp | is_idxs | is_rids; m_r <= {bk, r2}; m_d <= is_idx ? 2'd2 : 2'd0;
                    m_sz <= is_idx ? 2'd2 : is_ldp ? op[1:0] + 2'd1 : op[1:0] - 2'd1;
                    if (is_idxs | is_rids) begin sx <= 1; sx_r <= {bk, r2}; m_dn <= 1; end
                end
                if (is_mm) begin
                    mm <= {1'b0, mtxc[3:0]} + 5'd1; mm_h <= 0; mm_f <= 1; mm_r <= r1; mm_t <= r2; mm_s <= mtxa;
                end
            end
            if (mi_go) begin
                mi <= mi == 2'd1 ? 2'd2 : 2'd0;
                mi_l <= iw;
            end

            // ---- Unterbrechung
            if (irqgo) begin
                iq <= 4'd14; imask <= 1; iqp <= 0; if (~iqp) iq_pc <= ir_pc - 23'd1;
                iq_n <= (il[5] & ien[5]) ? 3'd5 : (il[4] & ien[4]) ? 3'd4 : (il[3] & ien[3]) ? 3'd3 :
                        (il[2] & ien[2]) ? 3'd2 : (il[1] & ien[1]) ? 3'd1 : 3'd0;
            end else if (inq & used) iq <= iq == 4'd8 ? 4'd0 : iq == 4'd15 ? 4'd1 : iq + 4'd1;   // 14, 15: zwei Leertakte (Summe 36,9 gemessen)

            // ---- Schlange und ir
            if (take) begin
                ir <= cq[63:48]; ir_v <= 1; ir_pc <= qpc; ir_s <= (jgo & ~inq) | jneed; qpc <= qpc + 23'd1;
            end else if (adv) begin ir_v <= 0; end
            q  <= take ? cq << 16 : cq;
            qn <= rem;
            fi_v <= f_go; fi_h <= fpc[1];
            if (f_go) fpc <= {fpc[23:2] + 22'd1, 1'b0};
            if (fx_go) fpc <= fpc + 23'd1;
            if (flush) begin
                q <= 0; qn <= 0; fi_v <= 0; fx_v <= 0;
                if ((fx_p & ~(x_rvalid & t0[11]))) fx_k <= 1;
                if (inq) ir_v <= 0;
            end

            // ---- Sprungziel
            if (jgo) begin
                jp <= 1; jf <= is_jmp; jc <= is_jmp ? 2'd0 : 2'd1; jneed <= ~inq & cn == 3'd0;
                jt <= (inq ? iq_pc : ir_pc) + 23'd1 + {{18{r1[4]}}, r1};
            end else if (jp) begin
                jf <= 0;
                jt <= jtn;
                if (jc != 2'd0) jc <= jc - 2'd1;
                if (jneed & take) jneed <= 0;
                if (jfin) begin jp <= 0; fpc <= jtn; qpc <= jtn; end
            end

            // ---- Steuerregister schreiben
            for (k = 0; k < 6; k = k + 1) if (irq_in[k] & ien[k]) il[k] <= 1;
            if (c_we) case (c_a)
                4'd0: begin
                    {fn, fc, fz} <= c_d[2:0];
                    if (iqv) begin iqp <= 1; iq_pc <= ir_pc - 23'd1; end else if (~c_d[3]) imask <= 0;             // setzen kann nur die Unterbrechung (ANNAHME)
                    ien <= {DSP ? c_d[16] : 1'b0, c_d[8:4]};
                    regpage <= c_d[14]; dmaen <= c_d[15];
                    for (k = 0; k < 5; k = k + 1) if (c_d[9 + k]) il[k] <= 0;
                    if (c_d[17]) il[5] <= 0;
                end
                4'd1: mtxc <= c_d[4:0];
                4'd2: mtxa <= c_d[15:2];
                4'd3: bigend <= c_d;
                4'd4: pcr <= c_d[23:1];
                4'd5: begin
                    rgo <= c_d[0]; sstep <= c_d[3]; hog <= c_d[11];
                    if (c_d[1]) cpu_int <= 1;
                    if (c_d[4]) stepgo <= 1;
                end
                4'd6: if (DSP) modmask <= c_d; else hidata <= c_d;
                4'd7: divfrac <= c_d[0];
                default: ;
            endcase

            // ---- Start und Halt
            if (c_we & c_a == 4'd5 & c_d[0] & ~rgo) begin
                fpc <= pcr; qpc <= pcr; q <= 0; qn <= 0; ir_v <= 0; ir_s <= 0; jp <= 0; jneed <= 0; mi <= 0; iq <= 0; fi_v <= 0;
                sx <= 0; mm <= 0; mlk <= 0; if (fx_p) fx_k <= 1;
            end
            if (c_we & c_a == 4'd5 & ~c_d[0] & rgo) pcr <= ir_pc;
        end
endmodule
