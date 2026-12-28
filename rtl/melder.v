// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Melder fuer Programmierer: spiegelt den Jaguar in den gemeinsamen Speicher des MiSTer (DDR3), der PC liest ihn dort (tools/aj.py).
// Er hoert nur mit, der Jaguar laeuft Takt fuer Takt gleich. Beschreibung und Aufteilung: docs/ENTWICKLER.md.
//   +000000  DRAM, 2 MB            +200000  geschriebene Worte $F00000 bis $F1FFFF (nur ueber den Bus)
//   +220000  Stand: Halbbild, Zaehler   +230000  Textring, 64 KB ($F1FFF0)
//   +240000  Auftrag vom PC: {"JC", Folge, Kopf mit Anzahl und Tasten}, dahinter je Zugriff zwei Phrasen {1 = schreiben, Bytes, 0, Adresse}, {Wert}
//   +250000  gelesene Phrasen, je Zugriff ein Platz
module melder(
    input             clk, an,
    // Auftraege an den SDRAM
    input             c_tgl, c_we, c_ref, c_rom,
    input      [23:3] c_a,
    input       [7:0] c_be,
    input      [63:0] c_d,
    // Registerschreiben ueber den Bus
    input             io_w,
    input      [16:1] io_a,
    input      [15:0] io_d,
    // Bild und Zaehler
    input             halt, vblank, ce,
    input      [23:0] rgb,
    input       [7:0] sig,                        // zaehlt je Takt, in dem das Signal 1 ist
    // Auftrag vom PC
    output reg [31:0] taste,
    output reg        neustart,
    output            neub,                       // neues Bild gezeigt
    // Zugriffe auf den Bus des Jaguars (rtl/pctor.v)
    output reg        q_req, q_we,
    output reg [23:3] q_a,
    output reg  [7:0] q_be,
    output reg [63:0] q_d,
    input             q_fertig,
    input      [63:0] q_q,
    // DDR3
    input             busy,
    output reg [18:0] ra,                         // Phrase in den 4 MB
    output reg  [7:0] rbe,
    output reg [63:0] rd_d,
    output reg        we, rd,
    input      [63:0] q,
    input             qv
);
    function [63:0] dreh(input [63:0] x);
        dreh = {x[7:0], x[15:8], x[23:16], x[31:24], x[39:32], x[47:40], x[55:48], x[63:56]};
    endfunction
    function [7:0] dreh8(input [7:0] x);
        dreh8 = {x[0], x[1], x[2], x[3], x[4], x[5], x[6], x[7]};
    endfunction
    reg         ein;                              // PC meldet sich
    // ---------------------------------------------------------------- Vier Quellen, je ein Platz; in Jaguar-Reihenfolge der Bytes
    reg         halto;
    reg         tgo, v1, v2, v3, v4, ganz;
    reg  [90:0] e1, e2, e3;
    reg  [15:0] tz;                               // Zeichen bisher
    reg   [3:0] sn;                               // Phrase des Standes
    reg         vbo;
    reg  [31:0] feld, bilder, takte, voll, hash, hasho;
    reg  [31:0] z[0:7];
    wire        wd  = c_tgl != tgo & c_we & ~c_ref & ~c_rom;
    wire        txt = io_w & io_a == 16'hFFF8;
    wire [63:0] st = sn == 4'd8 ? {32'h414A4531, feld} : sn == 4'd0 ? {bilder, takte} : sn == 4'd1 ? {voll, 13'd0, ganz, 1'b0, halt, tz} :
                     sn == 4'd2 ? {z[0], z[1]} : sn == 4'd3 ? {z[2], z[3]} : sn == 4'd4 ? {z[4], z[5]} : sn == 4'd5 ? {z[6], z[7]} : {48'd0, erledigt};
    wire [90:0] e4 = {19'h44000 | (sn == 4'd8 ? 19'd0 : {15'd0, sn} + 19'd1), 8'hFF, st};
    // Schlange
    (* ramstyle = "M10K, no_rw_check" *) reg [90:0] f[0:511];
    reg   [8:0] wp, rp;
    reg  [90:0] fq;
    reg         fv, lz;                           // lz: Auftrag des PC wird gelesen
    wire        w1 = v1, w2 = v2 & ~v1, w3 = v3 & ~v1 & ~v2, w4 = v4 & ~v1 & ~v2 & ~v3;
    wire        w5 = v5 & ~v1 & ~v2 & ~v3 & ~v4;
    wire        fw = w1 | w2 | w3 | w4 | w5;
    wire        fl = wp + 9'd1 == rp;
    wire [90:0] fe = w1 ? e1 : w2 ? e2 : w3 ? e3 : w4 ? e4 : e5;
    wire        pop = fv & ~busy;
    wire  [8:0] rn = pop ? rp + 9'd1 : rp;
    reg   [6:0] pul;                              // Halbbilder ohne neue Meldung vom PC
    reg  [15:0] folge;
    reg         holen;
    // Zugriffe: erste Phrase holen, zweite holen, am Bus ausfuehren
    reg  [15:0] erledigt;                         // Folge, deren Zugriffe fertig sind
    reg   [6:0] an_n, an_i;                       // Zahl, laufender
    reg   [1:0] zs;                               // 0 Ruhe, 1 und 2 holen, 3 am Bus
    reg         zh, v5;
    reg  [90:0] e5;
    wire [63:0] qj = dreh(q);                     // in Jaguar-Reihenfolge
    assign neub = vblank & ~vbo & hash != hasho;
    integer i;
    always @(posedge clk) begin if (fw & ~fl) f[wp] <= fe; fq <= f[rn]; end
    always @(posedge clk) begin
        tgo <= c_tgl; vbo <= vblank; neustart <= 0;
        if (w1) v1 <= 0; if (w2) v2 <= 0; if (w3) v3 <= 0; if (w5) v5 <= 0;
        if (w4) begin if (sn == 4'd8) v4 <= 0; sn <= sn == 4'd6 ? 4'd8 : sn + 4'd1; end       // der Kopf zuletzt
        if (ein) begin
            if (wd)  begin v1 <= 1; e1 <= {1'b0, c_a[20:3], c_be, c_d}; end
            if (io_w) begin v2 <= 1; e2 <= {5'b10000, io_a[16:3], 8'hC0 >> {io_a[2:1], 1'b0}, {4{io_d}}}; end
            if (txt) begin v3 <= 1; tz <= tz + 16'd1; e3 <= {6'b100011, tz[15:3], 8'h80 >> tz[2:0], {8{io_d[7:0]}}}; end
        end
        if (fw) begin if (fl) voll <= voll + 32'd1; else wp <= wp + 9'd1; end
        rp <= rn; fv <= rn != wp;
        // Zaehler laufen durch, der PC bildet Unterschiede
        takte <= takte + 32'd1;
        for (i = 0; i < 8; i = i + 1) if (sig[i]) z[i] <= z[i] + 32'd1;
        if (ce & ~vblank) hash <= {hash[26:0], hash[31:27]} + {8'd0, rgb};
        if (vblank & ~vbo) begin
            feld <= feld + 32'd1; hasho <= hash; hash <= 0; if (hash != hasho) bilder <= bilder + 32'd1;
            if (ein) begin v4 <= 1; sn <= 0; end
            holen <= 1; if (~&pul) pul <= pul + 7'd1; else begin ein <= 0; taste <= 0; ganz <= 0; end
        end
        halto <= halt; if (ein & halt & ~halto) ganz <= 1;            // Neustart leert das DRAM: ab hier ist der Spiegel vollstaendig
        // Ausgang
        if (~busy) begin
            we <= fv; rd <= 0;
            if (fv) begin {ra, rd_d} <= {fq[90:72], dreh(fq[63:0])}; rbe <= dreh8(fq[71:64]); end
            else if (holen & ~lz & zs == 2'd0) begin rd <= 1; ra <= 19'h48000; rbe <= 8'hFF; holen <= 0; lz <= 1; end
            else if (zh & ~lz) begin rd <= 1; ra <= 19'h48002 + {11'd0, an_i, zs[1]}; rbe <= 8'hFF; zh <= 0; lz <= 1; end
        end
        // Auftrag: {"JC", Folge, Tasten} in Jaguar-Reihenfolge; Bit 31 der Tasten: neu starten. Ohne neue Folge ist nach 2 s Schluss
        if (qv & lz) begin
            lz <= 0;
            if (zs == 2'd1) begin q_we <= qj[56]; q_be <= qj[55:48]; q_a <= qj[23:3]; zs <= 2'd2; zh <= 1; end
            else if (zs == 2'd2) begin q_d <= qj; zs <= 2'd3; q_req <= ~halt; end
            else if (q[7:0] == 8'h4A & q[15:8] == 8'h43 & {q[23:16], q[31:24]} != folge) begin
                folge <= {q[23:16], q[31:24]}; pul <= 0; ein <= folge != 16'd0 | ein;         // die erste gelesene Folge kann alt sein
                taste <= {8'd0, q[47:40], q[55:48], q[63:56]}; neustart <= q[39] & ein;
                an_n <= q[38:32]; an_i <= 0;
                if (ein & q[38:32] != 7'd0) begin zs <= 2'd1; zh <= 1; end else erledigt <= {q[23:16], q[31:24]};
            end
        end
        if (zs == 2'd3 & (q_fertig | halt) & ~v5) begin
            q_req <= 0; if (~q_we) begin v5 <= 1; e5 <= {12'h940, an_i, 8'hFF, halt ? 64'd0 : q_q}; end
            an_i <= an_i + 7'd1;
            if (an_i + 7'd1 == an_n) begin zs <= 0; erledigt <= folge; end else begin zs <= 2'd1; zh <= 1; end
        end
        if (~an) begin
            erledigt <= 0; an_n <= 0; an_i <= 0; zs <= 0; zh <= 0; v5 <= 0; q_req <= 0;
            ein <= 0; v1 <= 0; v2 <= 0; v3 <= 0; v4 <= 0; ganz <= 0; tz <= 0; sn <= 0; feld <= 0; bilder <= 0; takte <= 0; voll <= 0; hash <= 0; hasho <= 0;
            wp <= 0; rp <= 0; fv <= 0; lz <= 0; pul <= 0; folge <= 0; holen <= 0; we <= 0; rd <= 0; taste <= 0; neustart <= 0; tgo <= 0; vbo <= 0; halto <= 1;
            for (i = 0; i < 8; i = i + 1) z[i] <= 0;
        end
    end
endmodule
