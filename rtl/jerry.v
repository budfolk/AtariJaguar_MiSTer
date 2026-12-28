// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Jerry: Rechenwerk (DSP) mit 8 KB RAM und Wellentabellen, zwei Zeitgeber, Unterbrechungen, Tonausgang, Steuerpulte.
// Quellen: docs/ORIGIN.md. Es fehlen: serielle Schnittstelle (ASI), PWM-Ausgang (am Jaguar nicht angeschlossen).
module jerry(
    input             clk, reset,
    // Zugriffe der anderen ($F10000 bis $F1FFFF), wortweise, Lesewert im Takt danach
    input             e, we,
    input      [15:1] a,
    input      [15:0] d, h,                       // h: oberes Wort zum unteren
    output     [15:0] q,
    // Rechenwerk am Bus
    output            j_req, j_we,
    output     [23:3] j_a,
    output      [7:0] j_be,
    output     [63:0] j_d,
    output            j_keep,                     // weiterer Zugriff folgt gleich
    input             j_ack, j_rvalid,
    input       [5:0] due,
    input      [63:0] rdata,
    output            irq,                        // an Tom
    // Steuerpulte, 1 = gedrueckt: {Pause, Option, C, B, A, 3, 6, 9, #, 2, 5, 8, 0, 1, 4, 7, *, rechts, links, runter, hoch}
    input      [20:0] pad1, pad2,
    input             ext,                        // Flanke am Eingang fuer fremde Unterbrechungen (CD-Laufwerk)
    input             x_e,                        // CD-Ton: ein Paar
    input      [31:0] x_d,
    input             ntsc, ee,                   // ee: Antwort des EEPROM
    output     [15:0] snd_l, snd_r,
    output            snd_e, mute, laeuft          // laeuft: Rechenwerk arbeitet
);
    // ---------------------------------------------------------------- Aufteilung der Adressen
    wire        zt = e & a[15:12] == 4'h0;        // Zeitgeber, Unterbrechungen, ASI
    wire        zj = e & a[15:11] == 5'b01000;    // Steuerpulte
    wire        zd = e & (a[15:6] == 10'h284 | a[15:12] == 4'hB | a[15:12] == 4'hC);     // Register und RAM des Rechenwerks
    wire        zs = e & a[15:6] == 10'h285;      // $F1A140 bis $F1A17F
    // wortweise: erst das untere Wort schreibt das Langwort (TRM S. 100)

    // ---------------------------------------------------------------- Zeitgeber und Unterbrechungen
    wire        i1, i2, is, cpu_int;
    wire [15:0] c1, m1, c2, m2;
    wire        tw = zt & we & a[11:3] == 9'd0;
    timer t1(.clk(clk), .reset(reset), .we0(tw & a[2:1] == 2'd0), .we1(tw & a[2:1] == 2'd1), .d(d), .irq(i1), .pc(c1), .pd(m1));
    timer t2(.clk(clk), .reset(reset), .we0(tw & a[2:1] == 2'd2), .we1(tw & a[2:1] == 2'd3), .d(d), .irq(i2), .pc(c2), .pd(m2));
    reg   [5:0] ien, ip;
    wire  [5:0] iset = {is, 1'b0, i2, i1, cpu_int, ext} & ien;
    // Tom sieht nur die steigende Flanke der gemeinsamen Leitung: Bleibt eine Quelle stehen, kommt keine andere durch (gemessen, jirq.s)
    reg         ipo;
    assign irq = |ip & ~ipo;
    always @(posedge clk) begin
        ip <= ip | iset; ipo <= |ip;
        if (zt & we & a[11:1] == 11'h010) begin ien <= d[5:0]; ip <= (ip | iset) & ~d[13:8]; end
        if (reset) begin ien <= 0; ip <= 0; ipo <= 0; end
    end

    // ---------------------------------------------------------------- Steuerpulte: vier Spalten, 0 = gewaehlt und 0 = gedrueckt
    reg   [7:0] col;
    reg         jen, ton;
    assign mute = ~ton;
    always @(posedge clk) begin
        if (zj & we & ~a[1]) begin col <= d[7:0]; ton <= d[8]; jen <= d[15]; end
        if (reset) begin col <= 8'hFF; ton <= 0; jen <= 0; end
    end
    wire  [7:0] cs = jen ? ~col : 8'd0;           // Pult 1 an Bit 0 bis 3, Pult 2 an Bit 7 bis 4
    wire  [3:0] z1 = {4{cs[0]}} & pad1[3:0] | {4{cs[1]}} & pad1[7:4] | {4{cs[2]}} & pad1[11:8] | {4{cs[3]}} & pad1[15:12];
    wire  [3:0] z2 = {4{cs[7]}} & pad2[3:0] | {4{cs[6]}} & pad2[7:4] | {4{cs[5]}} & pad2[11:8] | {4{cs[4]}} & pad2[15:12];
    wire  [1:0] b1 = {|(cs[3:0] & pad1[19:16]), cs[0] & pad1[20]};
    wire  [1:0] b2 = {|({cs[4], cs[5], cs[6], cs[7]} & pad2[19:16]), cs[7] & pad2[20]};

    // ---------------------------------------------------------------- Rechenwerk
    assign laeuft = go;
    wire        xr, xw, xa, xv, xst, n_e, n_w;
    wire [23:0] xad;
    wire  [1:0] xs;
    wire  [7:0] xbe;
    wire [63:0] xwd, xrd;
    wire [14:2] n_a;
    wire [31:0] n_d, s_q;
    reg  [31:0] n_q;
    wire        s_ack, go, dma, hog;
    jrisc #(.DSP(1), .RAMAW(11), .MIX(22), .XORD(1), .HOLD(0), .REGS(24'hF1A100), .RAM(24'hF1B000)) dsp(.clk(clk), .ce(1'b1), .reset(reset),
        .s_req(zd & (~we | a[1])), .s_we(we), .s_addr(a[15:2]), .s_wdata({h, d}), .s_ack(s_ack), .s_rdata(s_q),
        .x_req(xr), .x_we(xw), .x_addr(xad), .x_size(xs), .x_be(xbe), .x_wdata(xwd), .x_ack(xa), .x_acc(xst), .x_rvalid(xv), .x_rdata(xrd),
        .io_req(n_e), .io_we(n_w), .io_addr(n_a), .io_wdata(n_d), .io_rdata(n_q),
        .irq({2'b00, i2, i1, is, 1'b0}), .cpu_int(cpu_int), .go(go), .dma_en(dma), .bus_hog(hog));
    gate16 tor(.clk(clk), .reset(reset), .x_req(xr), .x_we(xw), .x_a(xad[23:3]), .x_be(xbe), .x_d(xwd), .x_ack(xa), .x_st(xst), .x_rvalid(xv), .x_rdata(xrd),
        .m_req(j_req), .m_keep(j_keep), .m_we(j_we), .m_a(j_a), .m_d(j_d), .m_be(j_be), .m_ack(j_ack), .m_rvalid(j_rvalid), .m_due(due), .rdata(rdata));

    // ---------------------------------------------------------------- Tonausgang; das Rechenwerk geht vor
    wire [15:0] sstat, rl, rr;
    function [15:0] sq(input [2:0] n); sq = n == 3'd2 ? rl : n == 3'd3 ? rr : n == 3'd4 ? sstat : 16'd0; endfunction
    wire        n_s = n_e & ~n_a[14] & n_a[13];
    wire        s_w = n_s & n_w | zs & we & a[1];
    jton ton16(.clk(clk), .reset(reset), .w_e(s_w), .w_a(n_s & n_w ? n_a[4:2] : a[4:2]), .w_d(n_s & n_w ? n_d[15:0] : d), .x_e(x_e), .x_d(x_d), .rl(rl), .rr(rr), .sstat(sstat), .irq(is),
        .dl(snd_r), .dr(snd_l), .neu(snd_e));

    // ---------------------------------------------------------------- Wellentabellen, 1024 Werte mit 16 Bit; Inhalt nicht im Projekt (docs/ORIGIN.md)
    (* ramstyle = "M10K", ram_init_file = "wave.mif" *) reg [15:0] wave[0:1023];
    // synthesis translate_off
    initial $readmemh("wave.hex", wave);
    // synthesis translate_on
    reg  [15:0] wq, wb;
    reg         nr;
    reg  [15:0] nst;
    always @(posedge clk) begin wq <= wave[n_a[11:2]]; nr <= n_a[14]; nst <= sq(n_a[4:2]); end
    always @(posedge clk) wb <= wave[a[11:2]];
    always @* n_q = nr ? {{16{wq[15]}}, wq} : {16'd0, nst};

    // ---------------------------------------------------------------- Lesen von aussen
    reg   [2:0] art;
    reg         lo;
    reg  [15:0] v;
    always @(posedge clk) begin
        lo <= a[1]; art <= zd ? 3'd0 : a[15:12] == 4'hD ? 3'd1 : 3'd2;
        v <= {16{a[15:12] == 4'h4}};                                            // was es nicht gibt (jirq.s)
        if (zt) case ({a[11:1], 1'b0})
            12'h020: v <= {10'd0, ip};
            12'h030: v <= 16'h00FF; 12'h032: v <= 16'h2100;                     // ASI in Ruhe: Leitung 1, Sendespeicher leer
            12'h036: v <= c1; 12'h038: v <= m1; 12'h03A: v <= c2; 12'h03C: v <= m2;
            default: ;
        endcase
        if (zj & ~a[2]) v <= a[1] ? {11'h7FB, ntsc, ~b2, ~b1} : {~z2, ~z1, ~jen | col[7], 6'h3F, ee};     // untere Bits wie gemessen, Regel ANNAHME
        if (zs) v <= ~a[5] & a[1] ? sq(a[4:2]) : 16'd0;
    end
    assign q = art == 3'd0 ? (lo ? s_q[15:0] : s_q[31:16]) : art == 3'd1 ? (lo ? wb : {16{wb[15]}}) : v;
endmodule
