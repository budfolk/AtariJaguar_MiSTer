// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Jaguar und Lader an einer SDRAM-Steuerung.
module kern(
    input             clk, an, reset,
    input             d_on, d_wr,
    input      [26:0] d_a,
    input      [15:0] d_d,
    input             d_b,                        // boot.rom
    output            d_wait, halt,
    input             ready,
    output            c_tgl, c_we, c_ref, c_rom, c_hit,
    output     [23:3] c_a,
    output      [7:0] c_be,
    output     [63:0] c_d,
    input      [63:0] s_rdata,
    output            ce_all, hblank, vblank, hs, vs,
    output      [7:0] r, g, b,
    input             anz,                        // Leistungsanzeige im Bild (anzeige.v)
    output     [15:0] snd_l, snd_r,
    output            snd_e, mute,
    input      [31:0] joy0, joy1,                 // Pads wie vom MiSTer
    input             pal,                        // 50 Hz
    // Spielstand (sicher.v): Sektor 0 der eingehaengten Datei
    input             ein, ro, voll, ack, bwe,
    input       [7:0] ba,
    input      [15:0] bd,
    output     [15:0] bq,
    output            rd, wr,
    // CD-Abbild (scheibe.v)
    input             s_ein, s_voll, s_ack, s_bwe,
    input      [10:0] s_ba,
    input      [15:0] s_bd,
    output            s_rd,
    output     [31:0] s_lba,
    // gemeinsamer Speicher (melder.v)
    input             dbusy, dqv,
    output     [18:0] da,
    output      [7:0] dbe,
    output     [63:0] dd,
    output            dwe, drd,
    input      [63:0] dq
);
    wire        j_tgl, j_we, j_ref, j_rom, j_hit, l_ref, l_rom;
    wire        s_neu, s_falsch, cds;
    wire  [2:0] mld;
    wire        l_rd, fehl;
    wire        cd_an, z_neu, z_pop, z_da;
    wire  [7:0] t_a;
    wire [31:0] t_q, z_d;
    wire [19:0] z_lba;
    scheibe scheibe(.clk(clk), .an(an), .ein(s_ein), .voll(s_voll), .rd(s_rd), .lba(s_lba), .ack(s_ack), .bwe(s_bwe), .ba(s_ba), .bd(s_bd), .cd_an(cd_an), .neu(s_neu), .falsch(s_falsch),
        .t_a(t_a), .t_q(t_q), .z_neu(z_neu), .z_pop(z_pop), .z_lba(z_lba), .z_da(z_da), .z_d(z_d));
    wire        ntsc, gross, wart, e_neu, e_we;
    wire  [5:0] e_a;
    wire [15:0] e_d, e_q;
    wire        p_w, neustart;
    wire [16:1] p_a;
    wire [15:0] p_d;
    wire  [7:0] sig;
    wire [31:0] taste;
    wire        neub, q_req, q_we, q_fertig;
    wire [23:3] q_a;
    wire  [7:0] q_be, jr, jg, jb;
    wire [63:0] q_d, q_q;
    anzeige anzeige(.clk(clk), .an(an), .ein(anz), .neub(neub), .tom_an(sig[0]), .blt_an(sig[2]), .obj_an(sig[3]), .ce(ce_all), .hblank(hblank), .vblank(vblank),
        .ri(mr), .gi(mg), .bi(mb), .r(r), .g(g), .b(b));
    wire  [7:0] mr, mg, mb;
    meldung meldung(.clk(clk), .nr(mld), .hblank(hblank), .vblank(vblank), .ri(jr), .gi(jg), .bi(jb), .r(mr), .g(mg), .b(mb));
    melder melder(.clk(clk), .an(an), .c_tgl(c_tgl), .c_we(c_we), .c_ref(c_ref), .c_rom(c_rom), .c_a(c_a), .c_be(c_be), .c_d(c_d), .io_w(p_w), .io_a(p_a), .io_d(p_d),
        .halt(halt), .vblank(vblank), .ce(ce_all), .rgb({jr, jg, jb}), .sig(sig), .neub(neub), .q_req(q_req), .q_we(q_we), .q_a(q_a), .q_be(q_be), .q_d(q_d), .q_fertig(q_fertig), .q_q(q_q), .taste(taste), .neustart(neustart), .busy(dbusy), .ra(da), .rbe(dbe), .rd_d(dd),
        .we(dwe), .rd(drd), .q(dq), .qv(dqv));
    sicher sicher(.clk(clk), .an(an), .d_on(d_on & ~d_b), .ein(ein), .ro(ro), .voll(voll), .wart(wart), .rd(rd), .wr(wr), .ack(ack), .bwe(bwe), .ba(ba), .bd(bd), .bq(bq),
        .neu(e_neu), .e_we(e_we), .e_a(e_a), .e_d(e_d), .e_q(e_q));
    wire [23:3] j_a, l_a;
    wire  [7:0] j_be, l_be;
    wire [63:0] j_d, l_d;
    lader lader(.clk(clk), .an(an), .reset(reset | neustart), .wart(wart), .ready(ready), .d_on(d_on), .d_wr(d_wr), .d_a(d_a), .d_d(d_d), .d_wait(d_wait), .d_b(d_b), .s_neu(s_neu), .s_falsch(s_falsch), .cd_an(cd_an), .cds(cds), .mld(mld), .pal(pal), .ntsc(ntsc), .gross(gross), .halt(halt),
        .j_tgl(j_tgl), .m_tgl(c_tgl), .l_ref(l_ref), .l_rom(l_rom), .l_a(l_a), .l_be(l_be), .l_d(l_d), .l_rd(l_rd), .s_rdata(s_rdata), .fehl(fehl));
    // Ohne brauchbares SDRAM laeuft kein Startcode, der die Bildregister setzt: dann kommt der Bildtakt von notbild
    wire        n_ce, n_hb, n_vb, n_hs, n_vs, t_ce, t_hb, t_vb, t_hs, t_vs;
    wire  [7:0] tr, tg, tb;
    notbild notbild(.clk(clk), .an(an), .ce(n_ce), .hblank(n_hb), .vblank(n_vb), .hs(n_hs), .vs(n_vs));
    assign ce_all = fehl ? n_ce : t_ce;
    assign hblank = fehl ? n_hb : t_hb;
    assign vblank = fehl ? n_vb : t_vb;
    assign hs     = fehl ? n_hs : t_hs;
    assign vs     = fehl ? n_vs : t_vs;
    assign {jr, jg, jb} = fehl ? 24'h000060 : {tr, tg, tb};
    assign c_we  = halt ? ~l_ref & ~l_rd : j_we;
    assign c_ref = halt ? l_ref  : j_ref;
    assign c_rom = halt ? l_rom  : j_rom;
    assign c_hit = ~halt & j_hit;
    assign c_a   = halt ? l_a    : j_a;
    assign c_be  = halt ? l_be   : j_be;
    assign c_d   = halt ? l_d    : j_d;
    wire [20:0] pad1, pad2;
    pult p1(.j(joy0 | taste), .p(pad1));
    pult p2(.j(joy1), .p(pad2));
    jaguar jag(.clk(clk), .reset(halt), .gross(gross), .cds(cds), .cd_an(cd_an), .t_a(t_a), .t_q(t_q), .z_neu(z_neu), .z_pop(z_pop), .z_lba(z_lba), .z_da(z_da), .z_d(z_d), .ready(ready), .c_tgl(j_tgl), .c_we(j_we), .c_ref(j_ref), .c_rom(j_rom), .c_hit(j_hit), .c_a(j_a), .c_be(j_be),
        .c_d(j_d), .s_rdata(s_rdata), .ce_all(t_ce), .ce_pix(), .de(), .hblank(t_hb), .vblank(t_vb), .hs(t_hs), .vs(t_vs), .r(tr), .g(tg), .b(tb),
        .snd_l(snd_l), .snd_r(snd_r), .snd_e(snd_e), .mute(mute), .pad1(pad1), .pad2(pad2), .ntsc(ntsc), .e_neu(e_neu), .e_we(e_we), .e_a(e_a), .e_d(e_d), .e_q(e_q), .p_w(p_w), .p_a(p_a), .p_d(p_d), .sig(sig), .q_req(q_req), .q_we(q_we), .q_a(q_a), .q_be(q_be), .q_d(q_d), .q_fertig(q_fertig), .q_q(q_q), .jx_e(), .jx_we(), .jx_a(), .jx_d());
endmodule
