// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Tom: Bus, Objektprozessor, Bild, Rechenwerk und ihre Register. Vorrang am Bus: Jerry, Rechenwerk, Blitter, 68000.
module tom(
    input             clk, reset,
    input      [31:0] bank,                       // Baenke des Moduls (mbank.v)
    input             bank_neu, romfrei, cd_an,
    output            cd_e,                       // Zugriff auf das CD-Laufwerk, uebrige Leitungen wie Jerry
    // Register schreiben, wortweise ($F00000 bis $F007FE)
    input             w_e,
    input      [10:1] w_a,
    input      [15:0] w_d,
    output     [15:0] vc_q, hc_q,
    // Register und RAM des Rechenwerks, Langworte
    input             s_req, s_we,
    input      [15:2] s_a,
    input      [31:0] s_d,
    output     [31:0] s_q,
    // Jerry (j) und 68000 (k) am Bus
    input             j_req, j_we, j_keep, k_req, k_we,       // j_keep: Jerrys naechster Zugriff folgt gleich
    input      [23:3] j_a, k_a,
    input       [7:0] j_be, k_be,
    input      [63:0] j_d, k_d,
    output            j_ack, j_rvalid, k_ack, k_rvalid,
    output      [5:0] due,                        // mit *_ack: so viele Takte spaeter gelten die Lesedaten
    // Jerrys Register und RAM ($F10000 bis $F1FFFF), wortweise, Lesewert im Takt danach
    output            jx_e, jx_we,
    output     [15:1] jx_a,
    output     [15:0] jx_d, jx_h,
    input      [15:0] jx_q,
    input             irq_j,                      // Unterbrechung von Jerry
    output            irq_cpu, go,
    output     [63:0] rdata,
    output            irq_v, irq_op, irq_gpu,
    // SDRAM-Steuerung
    input             ready,
    output            c_tgl, c_we, c_ref, c_rom, c_hit,
    output     [23:3] c_a,
    output      [7:0] c_be,
    output     [63:0] c_d,
    input      [63:0] s_rdata,
    // Bild
    output            ce_all, ce_pix, de, hblank, vblank, hs, vs,
    output      [7:0] r, g, b,
    // fuer den Melder (mister/melder.v): Registerschreiben am Bus, Taetigkeit je Takt
    output            p_w,
    output     [16:1] p_a,
    output     [15:0] p_d,
    output      [6:0] sig
);
    reg [15:0] mc1, mc2;                          // MEMCON; Vorgabe wie am Skunkboard (Buch 3)
    reg [23:3] olp;
    reg        obf, obw;
    // Registerschreiben: von aussen (w_*) oder ueber den Bus (io_*)
    wire        io_e, io_we;
    wire [16:1] io_a;
    wire [15:0] io_d, io_h;
    reg  [15:0] io_q;
    wire        io_t = io_e & ~io_a[16] & io_a[15:11] == 5'd0;
    wire        r_e  = w_e | io_t & io_we;
    wire [10:1] r_a  = w_e ? w_a : io_a[10:1];
    wire [15:0] r_d  = w_e ? w_d : io_d;
    wire        pirq;
    timer pit(.clk(clk), .reset(reset), .we0(r_e & r_a == 10'h028), .we1(r_e & r_a == 10'h029), .d(r_d), .irq(pirq), .pc(), .pd());
    reg   [4:0] ien, ip;
    reg         sj;
    wire [15:0] regq;
    wire        cpu_int;
    wire  [4:0] iset = {irq_j, pirq, irq_op, cpu_int, irq_v};
    assign irq_cpu = |ip;
    always @(posedge clk) begin
        ip <= ip | iset & ien;
        if (r_e & r_a == 10'h070) begin ien <= r_d[4:0]; ip <= (ip | iset & ien) & ~r_d[12:8]; end
        if (reset) begin ien <= 0; ip <= 0; end
    end
    // Lesen: was es nicht zu lesen gibt, liefert MEMCON1 (Buch 14.3)
    assign regq = io_a[10:1] == 10'h001 ? mc2 : io_a[10:1] == 10'h002 ? hc_q : io_a[10:1] == 10'h003 ? vc_q :
                  io_a[10:3] == 8'h02 ? ob[{~io_a[2:1], 4'd0} +: 16] : io_a[10:1] == 10'h070 ? {11'd0, ip} : mc1;
    wire        io_l = io_e & ~io_a[16] & io_a[14:13] == 2'd0 & io_a[12:11] != 2'd0;     // Zeilenpuffer A, B, der gerade gefuellte; auch am Spiegel
    wire [15:0] lb_q;
    reg         slb, sfa;
    always @(posedge clk) begin sj <= io_a[16]; slb <= io_l; sfa <= io_t & io_a[10]; sfb <= io_a[9]; io_q <= regq; end
    reg         sfb;
    wire        io_cd;
    assign jx_e = io_e & io_a[16] & ~io_cd;
    assign cd_e = io_e & io_cd;
    assign jx_we = io_we;
    assign p_w = io_e & io_we, p_a = io_a, p_d = io_d;
    assign jx_a = io_a[15:1];
    assign jx_d = io_d;
    assign jx_h = io_h;

    always @(posedge clk) begin
        obw <= 0;
        if (r_e) case ({r_a, 1'b0})
            11'h000: mc1 <= r_d;
            11'h002: mc2 <= r_d;
            11'h020: olp[15:3] <= r_d[15:3];      // untere Haelfte an der unteren Adresse
            11'h022: olp[23:16] <= r_d[7:0];
            11'h026: begin obf <= r_d[0]; obw <= 1; end
            default: ;
        endcase
        if (reset) begin mc1 <= 16'h187B; mc2 <= 16'h35CC; obf <= 0; olp <= 0; end
    end

    wire [10:0] vc, hc;
    wire        start, sel, c_e0, c_e1;
    wire [15:0] bg;
    wire  [8:0] v_a, cl_a;
    wire [31:0] v_q;
    wire        v_on, lr_e, cl_e;
    assign vc_q = {5'd0, vc};
    assign hc_q = {5'd0, hc};
    video bild(.clk(clk), .reset(reset), .w_e(r_e & r_a[10:7] == 4'd0), .w_a(r_a[6:1]), .w_d(r_d), .vc(vc), .hc(hc), .start(start),
        .irq_v(irq_v), .sel(sel), .v_on(v_on), .bgc(bg), .v_a(v_a), .v_q(v_q), .c_e0(c_e0), .c_e1(c_e1), .c_a(cl_a), .ce_all(ce_all), .ce_pix(ce_pix), .de(de),
        .hblank(hblank), .vblank(vblank), .hs(hs), .vs(vs), .r(r), .g(g), .b(b));

    wire        o_req, o_we, o_ack, o_rv, o_lock, o_dv, o_dack, refr;
    wire [23:3] o_a;
    wire [63:0] o_d, ob;
    wire  [7:0] k0, k1;
    reg  [15:0] kq0, kq1;
    wire        e0, e1;
    wire  [8:0] ra0, ra1, wa0, wa1;
    wire [15:0] rq0, rq1, wd0, wd1;
    op obj(.clk(clk), .reset(reset), .start(start), .half(hc[10]), .vc(vc), .olp(olp), .obf_we(obw), .obf(obf), .irq_gpu(irq_gpu),
        .irq_stop(irq_op), .ob(ob), .req(o_req), .we(o_we), .adr(o_a), .lock(o_lock), .dv(o_dv), .d(o_d), .ack(o_ack), .rvalid(o_rv),
        .dack(o_dack), .refr(refr), .rdata(rdata), .cl_a0(k0), .cl_a1(k1), .cl_q0(kq0), .cl_q1(kq1), .lr_e(lr_e), .cl_e(cl_e), .lr_a0(ra0), .lr_a1(ra1), .lr_q0(rq0),
        .lr_q1(rq1), .lw_e0(e0), .lw_e1(e1), .lw_a0(wa0), .lw_a1(wa1), .lw_d0(wd0), .lw_d1(wd1));
    lbuf puffer(.clk(clk), .reset(reset), .sel(sel), .v_on(v_on), .r_e(lr_e), .p_e(io_l), .p_we(io_we), .p_b(io_a[12] & (~io_a[11] | sel)), .p_a(io_a[10:1]), .p_d(io_d), .p_q(lb_q),
        .r_a0(ra0), .r_a1(ra1), .r_q0(rq0), .r_q1(rq1), .w_e0(e0), .w_e1(e1), .w_a0(wa0), .w_a1(wa1),
        .w_d0(wd0), .w_d1(wd1), .v_a(v_a), .v_q(v_q), .c_e0(c_e0), .c_e1(c_e1), .c_a(cl_a), .bg(bg));

    // Farbtabelle doppelt: zwei Punkte je Takt. $F00400 und $F00600 sind dieselbe Tabelle
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] ka[0:255];
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] kb[0:255];
    wire pal_we = r_e & r_a[10];
    wire kf = io_t & io_a[10] & ~io_we & ~cl_e;       // Lesen vom Bus, wenn der Objektprozessor die Tabelle nicht braucht (ANNAHME)
    always @(posedge clk) begin if (pal_we) ka[r_a[8:1]] <= r_d; kq0 <= ka[kf ? io_a[8:1] : k0]; end
    always @(posedge clk) begin if (pal_we) kb[r_a[8:1]] <= r_d; kq1 <= kb[kf ? io_a[8:1] : k1]; end

    // Rechenwerk
    wire        xr, xw, xa, xc, xv, bl_req, bl_we;
    wire [23:0] xad;
    wire  [1:0] xs;
    wire  [7:0] xbe;
    wire [63:0] xwd, xrd;
    wire [14:2] bl_a;
    wire [31:0] bl_d;
    wire        g_dma, g_hog, g_sa;
    wire        irq_b, b_hi, b_busy, b_mw, b_late, b_dv, b_dack, b_still;
    wire  [1:0] b_turn;
    wire [23:3] b_a;
    wire  [7:0] b_be;
    wire [63:0] b_d;
    wire [31:0] b_q;
    reg  [31:0] bl_q;
    // Zugriffe ueber den Bus auf Blitter und Rechenwerk: wortweise, erst das untere Wort schreibt das Langwort (Buch 4.8)
    wire        io_b = io_e & ~io_a[16] & io_a[15:8] == 8'h22 | io_e & ~io_a[16] & io_a[15:8] == 8'hA2;
    wire        io_g = io_e & ~io_a[16] & (io_a[14:8] == 7'h21 | io_a[14:12] == 3'd3);
    wire        gs_e = s_req | io_g & (~io_we | io_a[1]);
    wire        gs_w = s_req ? s_we : io_we;
    wire [15:2] gs_a = s_req ? s_a : {1'b0, io_a[14:2]};
    wire [31:0] gs_d = s_req ? s_d : {io_h, io_d};
    blit blt(.clk(clk), .reset(reset), .w_e(bl_req & bl_we | io_b & io_we & io_a[1]), .w_a(bl_req & bl_we ? bl_a[7:2] : io_a[7:2]),
        .w_d(bl_req & bl_we ? bl_d : {io_h, io_d}), .r_a(bl_req ? bl_a[7:2] : io_a[7:2]), .r_q(b_q), .irq(irq_b), .busy(b_busy), .hoch(b_hi), .m_req(b_req), .m_we(b_mw),
        .m_late(b_late), .m_turn(b_turn), .m_a(b_a), .m_be(b_be), .m_ack(m_ack[2]), .m_rvalid(m_rvalid[2]), .m_due(m_due), .rdata(rdata),
        .d_v(b_dv), .d(b_d), .d_ack(b_dack), .d_still(b_still));
    always @(posedge clk) begin bl_q <= b_q; iog <= io_g; iobl <= io_b; iow1 <= io_a[1]; end
    reg         iog, iobl, iow1;
    wire [31:0] iol = iog ? s_q : bl_q;
    wire [15:0] ioqq = sj ? jx_q : slb ? lb_q : sfa ? (sfb ? kq1 : kq0) : iog | iobl ? (iow1 ? iol[15:0] : iol[31:16]) : io_q;
    jrisc #(.XORD(1), .HOLD(0)) gpu(.clk(clk), .ce(1'b1), .reset(reset), .s_req(gs_e), .s_we(gs_w), .s_addr(gs_a), .s_wdata(gs_d), .s_ack(g_sa), .s_rdata(s_q),
        .x_req(xr), .x_we(xw), .x_addr(xad), .x_size(xs), .x_be(xbe), .x_wdata(xwd), .x_ack(xa), .x_acc(xc), .x_rvalid(xv), .x_rdata(xrd),
        .io_req(bl_req), .io_we(bl_we), .io_addr(bl_a), .io_wdata(bl_d), .io_rdata(bl_q),
        .irq({1'b0, irq_b, irq_gpu, pirq, irq_j, 1'b0}), .cpu_int(cpu_int), .go(go), .dma_en(g_dma), .bus_hog(g_hog));
    wire        g_req, b_req;
    // Von einer gemeldeten Unterbrechung bis INT2 bekommen Rechenwerk und Blitter den Bus nicht (TRM S. 17, Buch 2b.3 und 7.4); DMAEN geht vor.
    // Sonst kommt der 68000 zuletzt, und waehrend eines Blits gar nicht (Buch 3.12)
    reg         khi;
    always @(posedge clk) begin
        if (irq_cpu | |(iset & ien)) khi <= 1; else if (r_e & r_a == 10'h071) khi <= 0;     // INT2 wirkt nur, wenn in INT1 nichts mehr ansteht (gemessen, vi.s)
        if (reset) khi <= 0;
    end
    // Mit BUSHI geht der Blitter vor Jerry, dem Rechenwerk und der Unterbrechung (TRM S. 8, Buch 9.5); vor dem Objektprozessor noch nicht.
    // Zwischen Jerrys Zugriffen kommt der 68000 dazwischen, wenn der Bus schon zurueckgegeben ist (gemessen, w68l.s und m68k S88)
    // Das Schreiben des Blitters folgt seinem Lesen, ohne dass Jerry dazwischen kommt (eingestellt auf bus_mutual, Buch 3.8), ausser der Blitter darf gerade selbst nicht
    reg         bl;
    always @(posedge clk) if (reset) bl <= 0; else if (|m_ack) bl <= m_ack[2] & ~b_mw;
    wire  [3:0] m_req = {k_req & (khi & ~b_hi | ~b_busy), b_req & (~khi | b_hi), g_req & (~khi & ~b_hi | g_dma), j_req & ~b_hi & ~(bl & b_req & b_mw & (~khi | b_hi))};
    assign      due = m_due;
    assign      sig = {b_req, j_req, k_req, o_lock | o_req, b_busy, g_req, go};       // Bit 1, 4, 5, 6: wartet auf den Bus
    wire  [3:0] m_ack, m_rvalid;
    wire  [1:0] m_sel;
    wire  [5:0] m_due;
    wire        m_we = m_sel == 2'd0 ? j_we : m_sel == 2'd1 ? xw : m_sel == 2'd2 ? b_mw : k_we;
    wire [23:3] m_a  = m_sel == 2'd0 ? j_a  : m_sel == 2'd1 ? xad[23:3] : m_sel == 2'd2 ? b_a : k_a;
    wire  [7:0] m_be = m_sel == 2'd0 ? j_be : m_sel == 2'd1 ? xbe : m_sel == 2'd2 ? b_be : k_be;
    wire [63:0] m_d  = m_sel == 2'd0 ? j_d  : m_sel == 2'd1 ? xwd : m_sel == 2'd2 ? b_d : k_d;
    assign j_ack = m_ack[0], j_rvalid = m_rvalid[0], k_ack = m_ack[3], k_rvalid = m_rvalid[3];
    gate tor(.clk(clk), .reset(reset), .x_req(xr), .x_ack(xa), .x_acc(xc), .x_rvalid(xv), .x_rdata(xrd), .x_we(xw), .m_req(g_req), .m_ack(m_ack[1]),
        .m_rvalid(m_rvalid[1]), .m_due(m_due), .rdata(rdata));

    wire  [3:0] romt = mc1[4:3] == 2'd0 ? 4'd10 : mc1[4:3] == 2'd1 ? 4'd8 : mc1[4:3] == 2'd2 ? 4'd6 : 4'd5;
    bus weg(.clk(clk), .bank(bank), .bank_neu(bank_neu), .romfrei(romfrei), .cd_an(cd_an), .io_cd(io_cd), .m_keep((xr | b_busy) & ~khi | j_keep), .m_late(m_sel == 2'd2 & b_late), .m_turn(m_sel == 2'd2 ? b_turn : 2'd0), .l_dv(b_dv), .l_d(b_d), .l_dack(b_dack), .l_still(b_still), .reset(reset), .refrate(mc2[11:8]), .romt(romt + 4'd1), .romw(mc1[2:1]), .m_due(m_due),
        .io_e(io_e), .io_we(io_we), .io_a(io_a), .io_d(io_d), .io_h(io_h), .io_q(ioqq), .op_req(o_req), .op_we(o_we), .op_lock(o_lock), .op_a(o_a),
        .op_dv(o_dv), .op_d(o_d), .op_ack(o_ack), .op_rvalid(o_rv), .op_dack(o_dack), .refr(refr), .m_req(m_req), .m_sel(m_sel), .m_we(m_we),
        .m_a(m_a), .m_be(m_be), .m_d(m_d), .m_ack(m_ack), .m_rvalid(m_rvalid), .rdata(rdata), .ready(ready), .c_tgl(c_tgl),
        .c_we(c_we), .c_ref(c_ref), .c_rom(c_rom), .c_hit(c_hit), .c_a(c_a), .c_be(c_be), .c_d(c_d), .s_rdata(s_rdata));
endmodule
