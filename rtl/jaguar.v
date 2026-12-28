// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Oberste Ebene des Jaguars: Tom, Jerry und der 68000.
module jaguar(
    input             clk, reset,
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
    // Ton: snd_e meldet ein neues Paar
    output     [15:0] snd_l, snd_r,
    output            snd_e, mute,
    // Steuerpulte, 1 = gedrueckt (Reihenfolge in jerry.v)
    input      [20:0] pad1, pad2,
    input             ntsc, cds, gross,              // gross: Modul ueber 6 MB
    // EEPROM laden und sichern (mister/sicher.v)
    output            e_neu,
    input             e_we,
    input       [5:0] e_a,
    input      [15:0] e_d,
    output     [15:0] e_q,
    // CD-Laufwerk (butch.v): angeschlossen, Verzeichnis und Daten der Scheibe
    input             cd_an,
    output      [7:0] t_a,
    input      [31:0] t_q,
    output            z_neu, z_pop,
    output     [19:0] z_lba,
    input             z_da,
    input      [31:0] z_d,
    // Melder: Registerschreiben am Bus, Taetigkeit je Takt
    output            p_w,
    output     [16:1] p_a,
    output     [15:0] p_d,
    output      [7:0] sig,
    // Zugriffe des PC (pctor.v)
    input             q_req, q_we,
    input      [23:3] q_a,
    input       [7:0] q_be,
    input      [63:0] q_d,
    output            q_fertig,
    output     [63:0] q_q,
    // nur zum Beobachten im Pruefstand: Zugriffe auf $F10000 bis $F1FFFF
    output            jx_e, jx_we,
    output     [15:1] jx_a,
    output     [15:0] jx_d, jx_h
);
    wire        irq, k_req, k_we, k_ack, k_rvalid, go, iv, io, ig, irq_j;
    wire        j_req, j_we, j_keep, j_ack, j_rvalid;
    wire [23:3] k_a, j_a;
    wire  [7:0] k_be, j_be;
    wire [63:0] k_d, j_d, rdata;
    wire  [5:0] due;
    wire [15:0] vc_q, hc_q, jy_q, mb_q;
    wire        mb_h, b_neu, romfrei;
    wire [31:0] bank;
    wire        cd_e, cd_irq, ton, b_aus;
    wire [15:0] cd_q;
    reg         cd_h;
    always @(posedge clk) cd_h <= cd_e;
    wire [15:0] jx_q = cd_h ? cd_q : mb_h ? mb_q : jy_q;
    butch butch(.clk(clk), .reset(reset), .e(cd_e), .we(jx_we), .a(jx_a[5:1]), .d(jx_d), .q(cd_q), .irq(cd_irq), .t_a(t_a), .t_q(t_q),
        .z_neu(z_neu), .z_lba(z_lba), .z_da(z_da), .z_d(z_d), .z_pop(z_pop), .ton(ton), .b_aus(b_aus));
    mbank mbank(.clk(clk), .reset(reset), .gross(gross), .cds(cds), .leer(b_aus), .e(jx_e), .we(jx_we), .a(jx_a), .d(jx_d), .hit(mb_h), .q(mb_q), .bank(bank), .neu(b_neu), .frei(romfrei));
    wire        ee_q;
    eeprom ee(.clk(clk), .reset(reset), .tkt(jx_e & jx_a[15:11] == 5'b01001), .di(jx_we & jx_d[0]), .cs(jx_e & jx_a[15:12] == 4'h5), .dq(ee_q), .neu(e_neu),
        .s_we(e_we), .s_a(e_a), .s_d(e_d), .s_q(e_q));
    wire [31:0] s_q;
    tom tom(.clk(clk), .reset(reset), .bank(bank), .bank_neu(b_neu), .romfrei(romfrei), .cd_an(cd_an), .cd_e(cd_e), .w_e(1'b0), .w_a(10'd0), .w_d(16'd0), .vc_q(vc_q), .hc_q(hc_q), .s_req(1'b0), .s_we(1'b0), .s_a(14'd0), .s_d(32'd0),
        .s_q(s_q), .j_req(j_req), .j_we(j_we), .j_keep(j_keep), .k_req(k_req), .k_we(k_we), .j_a(j_a), .k_a(k_a), .j_be(j_be), .k_be(k_be), .j_d(j_d), .k_d(k_d),
        .j_ack(j_ack), .j_rvalid(j_rvalid), .k_ack(k_ack), .k_rvalid(k_rvalid), .due(due), .jx_e(jx_e), .jx_we(jx_we), .jx_a(jx_a), .jx_d(jx_d), .jx_h(jx_h), .jx_q(jx_q),
        .irq_j(irq_j), .irq_cpu(irq), .go(go), .rdata(rdata), .irq_v(iv), .irq_op(io), .irq_gpu(ig), .ready(ready), .c_tgl(c_tgl), .c_we(c_we),
        .c_ref(c_ref), .c_rom(c_rom), .c_hit(c_hit), .c_a(c_a), .c_be(c_be), .c_d(c_d), .s_rdata(s_rdata), .ce_all(ce_all), .ce_pix(ce_pix), .de(de), .hblank(hblank), .vblank(vblank),
        .hs(hs), .vs(vs), .r(r), .g(g), .b(b), .p_w(p_w), .p_a(p_a), .p_d(p_d), .sig(sig[6:0]));
    jerry jerry(.clk(clk), .reset(reset), .e(jx_e), .we(jx_we), .a(jx_a), .d(jx_d), .h(jx_h), .q(jy_q), .j_req(j_req), .j_we(j_we), .j_a(j_a), .j_be(j_be), .j_d(j_d),
        .j_keep(j_keep), .j_ack(j_ack), .j_rvalid(j_rvalid), .due(due), .rdata(rdata), .irq(irq_j), .pad1(pad1), .pad2(pad2), .ntsc(ntsc), .ext(cd_irq), .x_e(ton), .x_d(z_d), .ee(ee_q),
        .snd_l(snd_l), .snd_r(snd_r), .snd_e(snd_e), .mute(mute), .laeuft(sig[7]));
    wire        u_req, u_we, u_ack, u_rv;
    wire [23:3] u_a;
    wire  [7:0] u_be;
    wire [63:0] u_d;
    pctor pctor(.clk(clk), .reset(reset), .c_req(u_req), .c_we(u_we), .c_a(u_a), .c_be(u_be), .c_d(u_d), .c_ack(u_ack), .c_rvalid(u_rv), .p_req(q_req), .p_we(q_we),
        .p_a(q_a), .p_be(q_be), .p_d(q_d), .p_fertig(q_fertig), .p_q(q_q), .k_req(k_req), .k_we(k_we), .k_a(k_a), .k_be(k_be), .k_d(k_d), .k_ack(k_ack),
        .k_rvalid(k_rvalid), .rdata(rdata));
    cpu m68k(.clk(clk), .reset(reset), .irq(irq), .k_req(u_req), .k_we(u_we), .k_a(u_a), .k_be(u_be), .k_d(u_d), .k_ack(u_ack), .k_rvalid(u_rv),
        .k_due(due), .rdata(rdata));
endmodule
