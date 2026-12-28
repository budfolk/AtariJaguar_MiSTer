// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Laden und Starten auf dem MiSTer: haelt den Jaguar an, schreibt das Modul ins SDRAM, leert das DRAM, legt einen eigenen Startcode ab
// und laesst den Jaguar los. Der Startcode ersetzt das Boot-ROM: Bildregister setzen, dann ins Modul (Einsprung bei $800404).
// Ohne Modul bleibt er nach den Bildregistern stehen: einfarbig blauer Schirm.
module lader(
    input             clk, an,                    // an = 0: Takt noch nicht stabil
    input             reset, wart,                // wart: Spielstand wird noch geholt
    input             ready,                      // SDRAM bereit
    // Datei vom MiSTer, wortweise, niederwertiges Byte zuerst
    input             d_on, d_wr,
    input             d_b,                        // es ist boot.rom, das CD-BIOS des Benutzers
    input      [26:0] d_a,
    input      [15:0] d_d,
    output            d_wait,
    // CD: eine Scheibe oder ein Modul startet, je nachdem, was zuletzt eingelegt wurde
    input             s_neu, s_falsch, cd_an,
    output reg        cds,                        // Start von CD: bei $800000 liegt das BIOS (Bank 15)
    output      [2:0] mld,                        // Meldung (meldung.v), 0 = keine
    input             pal,                        // Wahl im Menue, gilt ab dem naechsten Start
    output reg        ntsc,
    output            gross,                      // Modul ueber 6 MB: Bankregister an (mbank.v)
    output reg        halt,                       // Jaguar im Reset, SDRAM gehoert dem Lader
    // Auftraege an sdram.v
    input             j_tgl,
    output            m_tgl,
    output reg        l_ref, l_rom,
    output reg [23:3] l_a,
    output reg  [7:0] l_be,
    output reg [63:0] l_d
);
    localparam WARTE = 3'd0, LADEN = 3'd1, LEEREN = 3'd2, CODE = 3'd3, ENDE = 3'd4, LAUF = 3'd5;
    reg   [2:0] st;
    reg   [7:0] w;                                // Wartezeit, bis alte Auftraege sicher fertig sind
    reg  [17:0] n;
    reg         neu, da;                          // Daten gekommen, Modul geladen
    reg         gr;
    reg         bios, bfalsch, bweg;              // BIOS da / falsche Groesse / von einem Modul mit 16 MB ueberschrieben
    reg         b_o;
    reg         le;                               // zweiter Durchgang beim Leeren: Bank 14 fuer den leeren Schacht
    reg         sn;                               // Scheibe gewechselt: neu starten
    reg  [23:0] bl;                               // letzte Adresse von boot.rom
    wire        los = cds ? cd_an & bios : da;    // es gibt etwas zu starten
    assign gross = gr & ~cds;
    assign mld = ~cds ? 3'd0 : s_falsch ? 3'd4 : bweg ? 3'd3 : bfalsch ? 3'd2 : ~bios ? 3'd1 : 3'd0;
    reg         l_tgl, off, d_o;
    assign m_tgl = halt ? l_tgl : j_tgl ^ off;    // der Reset setzt j_tgl zurueck: das darf kein Auftrag sein

    // Kurze Schlange fuer die Worte der Datei
    reg  [38:0] f[0:15];
    reg   [3:0] fi, fo;
    wire  [3:0] fn = fi - fo;
    wire [38:0] fq = f[fo];
    assign d_wait = d_on & (st != LADEN | fn[3]);
    always @(posedge clk) if (d_wr) f[fi] <= {d_b ? {4'hF, d_a[19:1]} : d_a[23:1], d_d[7:0], d_d[15:8]};

    // Startcode, je Phrase ein Befehl "move.w #Wert,$F000xx"; Werte wie nach dem Boot-ROM (NTSC);
    // PAL: HP und VP gemessen, Raender aus Ataris Bildmitte und der Fernsehnorm (docs/ORIGIN.md)
    reg [23:0] r;
    always @* case (n[4:0])
        5'd0:  r = {8'h2E, ntsc ? 16'd844 : 16'd850};   5'd1:  r = {8'h30, ntsc ? 16'd1713 : 16'd1706};  5'd2:  r = {8'h32, ntsc ? 16'd125 : 16'd152};   5'd3:  r = {8'h34, ntsc ? 16'd1741 : 16'd1750};
        5'd4:  r = {8'h36, ntsc ? 16'd651 : 16'd657};   5'd5:  r = {8'h54, ntsc ? 16'd784 : 16'd788};   5'd6:  r = {8'h3E, ntsc ? 16'd523 : 16'd623};   5'd7:  r = {8'h40, ntsc ? 16'd500 : 16'd608};
        5'd8:  r = {8'h42, ntsc ? 16'd24 : 16'd34};    5'd9:  r = {8'h44, ntsc ? 16'd517 : 16'd618};   5'd10: r = {8'h4A, ntsc ? 16'd511 : 16'd613};   5'd11: r = {8'h4C, ntsc ? 16'd6 : 16'd5};
        5'd12: r = {8'h38, ntsc ? 16'd175 : 16'd195};   5'd13: r = {8'h3A, ntsc ? 16'd175 : 16'd195};   5'd14: r = {8'h3C, ntsc ? 16'd1663 : 16'd1660};  5'd15: r = {8'h46, ntsc ? 16'd38 : 16'd46};
        5'd16: r = {8'h48, 16'hFFFF};  5'd17: r = {8'h4E, 16'hFFFF};  5'd18: r = {8'h2A, 16'd0};     5'd19: r = {8'h2C, 16'd0};
        5'd20: r = {8'h58, los ? 16'd0 : 16'h1060};                    5'd21: r = {8'h20, 16'h3F00};  5'd22: r = {8'h22, 16'd0};
        default: r = {8'h28, 16'h06C1};
    endcase

    // Das erste Byte des Modulkopfs ($800400) nennt Takt (Bit 4 und 3) und Breite (Bit 2 und 1) des Moduls; der Startcode setzt damit MEMCON1
    reg   [3:0] hm, hb;                           // vom Modul, von boot.rom
    always @(posedge clk) if (d_wr & d_a[26:1] == 26'h200) begin if (d_b) hb <= d_d[4:1]; else hm <= d_d[4:1]; end
    wire [15:0] mc1 = {11'h0C3, cds ? hb : hm, 1'b1};

    reg   [1:0] bu;                               // naechster Auftrag fruehestens nach 4 Takten
    reg   [7:0] rt;
    reg         rf;                               // Auffrischen faellig (alle 200 Takte zwei am Chip)
    always @(posedge clk) begin
        if (bu != 2'd0) bu <= bu - 2'd1;
        if (rt == 8'd0) begin rt <= 8'd199; rf <= 1; end else rt <= rt - 8'd1;
        if (halt) off <= l_tgl; else l_tgl <= m_tgl;
        d_o <= d_on; b_o <= d_on & d_b;                      // d_b faellt zugleich mit d_on
        if (halt & st == LADEN) ntsc <= ~pal;
        if (d_on & ~d_o & ~d_b) begin gr <= 0; cds <= 0; end
        if (d_wr & d_b & d_a[26:20] == 7'd0) begin fi <= fi + 4'd1; bl <= d_a[23:0]; end
        if (d_wr & d_b) bl <= d_a[23:0];
        if (b_o & ~d_on) begin bios <= bl == 24'h03FFFE; bfalsch <= bl != 24'h03FFFE; bweg <= 0; end               // 256 KB
        if (s_neu) begin sn <= cds | cd_an | s_falsch; cds <= cd_an | s_falsch; end
        if (d_wr & ~d_b & d_a[26:24] == 3'd0) begin fi <= fi + 4'd1; neu <= 1; if (d_a[23:20] >= 4'd6) gr <= 1; if (d_a[23:20] == 4'hF) begin bios <= 0; bweg <= bios | bweg; end end        // hoechstens 16 MB
        case (st)
            WARTE: if (~ready) w <= 0; else begin w <= w + 8'd1; if (w == 8'd255) st <= LADEN; end
            LAUF:  begin rf <= 0; if (d_on | reset | sn) begin sn <= 0; halt <= 1; w <= 0; neu <= 0; st <= WARTE; end end
            default: if (bu == 2'd0) begin
                if (rf) begin rf <= 0; l_tgl <= ~l_tgl; l_ref <= 1; l_rom <= 0; l_a <= 21'd1; bu <= 2'd3; end
                else if (st == LADEN) begin
                    l_ref <= 0; l_rom <= 1; l_a <= {~fq[38], fq[37:18]}; l_be <= 8'hC0 >> {fq[17:16], 1'b0}; l_d <= {4{fq[15:0]}};
                    if (fi != fo) begin fo <= fo + 4'd1; l_tgl <= ~l_tgl; bu <= 2'd3; end
                    else if (~d_on & ~d_wr & ~reset) begin da <= da | neu; n <= 0; le <= 0; sn <= s_neu; st <= LEEREN; end
                end else if (d_on | reset | sn) st <= LADEN;
                else if (st == LEEREN) begin
                    l_ref <= 0; l_rom <= le; l_a <= le ? {4'h6, n[16:0]} : {3'd0, n}; l_be <= 8'hFF; l_d <= {64{le}}; l_tgl <= ~l_tgl; bu <= 2'd3;
                    n <= n + 18'd1; if (&n) begin le <= cds & ~le; if (~cds | le) st <= CODE; end
                    if (le & gr) da <= 0;                     // ein grosses Modul kann dort gelegen haben
                end else if (st == CODE) begin
                    l_ref <= 0; l_rom <= 0; l_be <= 8'hFF; l_tgl <= ~l_tgl; bu <= 2'd3; n <= n + 18'd1;
                    l_a <= 21'h7C0 + {16'd0, n[4:0]};                               // ab $3E00
                    l_d <= {16'h33FC, r[15:0], 24'h00F000, r[23:16]};
                    case (n[4:0])
                        5'd24: l_d <= los ? 64'h2E7C_0000_4000_2079 : {4{16'h60FE}};  // SP = $4000, Einsprung holen; sonst stehenbleiben
                        5'd25: l_d <= 64'h0080_0404_4ED0_4E71;
                        5'd26: begin l_a <= 21'd0; l_d <= 64'h0000_4000_0000_3DF4; end   // Startvektoren des 68000. Endet auf 4: fuer den Objektprozessor ein STOP,
                        5'd27: begin l_a <= 21'h7E0; l_d <= 64'd4; end                    // Objektliste bei $3F00: nur STOP. Loescht ein Spiel sie, fuehrt der Verweis 0 auf Phrase 0
                        5'd28: begin l_a <= 21'h7BE; l_d <= {4{16'h4E71}}; end
                        5'd29: begin l_a <= 21'h7BF; l_d <= {16'h33FC, mc1, 32'h00F0_0000}; st <= ENDE; w <= 0; end   // ab $3DF4 nop bis zum Startcode
                        default: ;
                    endcase
                end else begin w <= w + 8'd1; if (w == 8'd15 & wart) w <= w; else if (w == 8'd15) begin st <= LAUF; halt <= 0; end end
            end
        endcase
        if (~an) begin gr <= 0; cds <= 0; bios <= 0; bfalsch <= 0; bweg <= 0; sn <= 0; bl <= 0; b_o <= 0; le <= 0; ntsc <= 1; d_o <= 0; st <= WARTE; w <= 0; halt <= 1; l_tgl <= 0; off <= 0; fi <= 0; fo <= 0; neu <= 0; da <= 0; bu <= 0; rf <= 0; rt <= 0; end
    end
endmodule
