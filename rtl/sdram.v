// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// SDRAM-Steuerung fuer ein MiSTer-Modul (16 Bit), clk4 = vierfacher Jaguar-Takt (106,36 MHz), phasengleich zum Jaguar-Takt.
// Zeitvertrag in Jaguar-Takten, Auftrag im Takt 0 gueltig (Register auf der Jaguar-Seite):
//   Treffer: Lesedaten bei 3 uebernehmen, naechster Auftrag fruehestens bei 2
//   neue Seite: Lesedaten bei 4, naechster Auftrag fruehestens bei 4        n Auffrischungen (c_a[6:3], je zwei am Chip): bei 4 n
// Eine DRAM-Seite des Jaguars (2 KB) ist doppelt so gross wie eine SDRAM-Zeile. Beide Haelften liegen deshalb in zwei Baenken, die
// immer zusammen geoeffnet werden: Baenke 0, 1 DRAM, Baenke 2, 3 Modul (16 MB). So bleibt die DRAM-Seite offen, wenn das Modul liest.
module sdram #(parameter [14:0] INITW = 15'd24000)(        // Takte nach dem Einschalten (225 us, verlangt sind 200)
    input             clk4, reset,
    input             c_tgl,          // wechselt mit jedem Auftrag
    input             c_we, c_ref, c_rom,
    input             c_hit,          // die Seite ist offen (weiss der Bus; hier zu vergleichen waere fuer 106 MHz zu langsam)
    input      [23:3] c_a,
    input       [7:0] c_be,           // Bit 7 = Byte 0
    input      [63:0] c_d,
    output     [63:0] rdata,
    output reg        ready,
    output reg [12:0] s_a,
    output reg  [1:0] s_ba,
    output reg        s_ras, s_cas, s_we,        // aktiv 0
    output     [15:0] s_dqo,
    output reg        s_oe,
    input      [15:0] s_dqi
);
    localparam NOP = 3'b111, ACT = 3'b011, RD = 3'b101, WR = 3'b100, PRE = 3'b010, REF = 3'b001, MRS = 3'b000;

    reg        tl, we, rom, b;                   // b: Bank im Paar
    reg [12:0] row;
    reg  [6:0] col;
    reg  [4:0] rc;                               // Auffrischungen am Chip, die noch fehlen
    reg  [4:0] st;                               // 0 Ruhe, 1.. neue Seite, 16.. Auffrischen
    reg [14:0] ic;
    reg  [1:0] wn;                               // noch zu schreibende Teile
    reg [63:0] wd;
    reg  [7:0] wm;
    reg  [7:0] rs;                               // Lesebefehl unterwegs: rs[4] = erster Teil liegt in dq
    reg [15:0] dq;
    reg [63:0] q;
    assign s_dqo = wd[63:48];
    assign rdata = q;

    wire        go    = c_tgl != tl & ready;
    wire [12:0] nrow  = c_rom ? c_a[23:11] : {3'd0, c_a[20:11]};     // 2 MB, Spiegel ab $200000
    wire        hit   = c_hit;
    wire        fast  = go & ~c_ref & hit;
    wire        late  = st == 5'd6;
    wire        xgo   = fast | late;                                 // Lese- oder Schreibbefehl
    wire        xwe   = late ? we : c_we;

    initial {s_ras, s_cas, s_we} = NOP;                              // schon vor dem ersten Takt nichts befehlen
    always @(posedge clk4) begin
        dq <= s_dqi;
        rs <= {rs[6:0], xgo & ~xwe};
        if (rs[4]) q[63:48] <= dq;
        if (rs[5]) q[47:32] <= dq;
        if (rs[6]) q[31:16] <= dq;
        if (rs[7]) q[15:0]  <= dq;

        {s_ras, s_cas, s_we} <= NOP;
        // Ohne Befehl sind Adresse und Bank dem Chip egal: sie haengen deshalb nicht davon ab, ob ein Auftrag kommt (kurzer Weg zum Pin).
        // s_a[12:11] ist auf dem Modul zugleich DQMH, DQML: muss niedrig sein, solange Lesedaten kommen; bei c_we kommen keine mehr
        s_a  <= {c_we ? ~c_be[7:6] : 2'b00, c_ref, 1'b0, c_a[9:3], 2'b00};
        s_ba <= {c_rom, c_a[10]};
        if (wn != 2'd0) begin
            wn <= wn - 2'd1; wd <= wd << 16; wm <= wm << 2; s_a[12:11] <= wm[5:4];
        end else s_oe <= 0;

        if (go) begin
            tl <= c_tgl; we <= c_we; rom <= c_rom; row <= nrow; col <= c_a[9:3]; b <= c_a[10];
            wd <= c_d; wm <= ~c_be;
            if (c_ref) begin
                st <= 5'd16; rc <= {c_a[6:3], 1'b0};
                {s_ras, s_cas, s_we} <= PRE;                         // s_a[10] = c_ref: alle Baenke
            end else if (~hit) begin
                st <= 5'd1;
                {s_ras, s_cas, s_we} <= PRE;
            end
        end
        if (st != 5'd0) begin
            st <= st + 5'd1;
            case (st)
                5'd1:  begin {s_ras, s_cas, s_we} <= PRE; s_a[10] <= 0; s_ba <= {rom, ~b}; end
                5'd3:  begin {s_ras, s_cas, s_we} <= ACT; s_a <= row; s_ba <= {rom, b}; end
                5'd5:  begin {s_ras, s_cas, s_we} <= ACT; s_a <= row; s_ba <= {rom, ~b}; end
                5'd6:  begin st <= 5'd0; s_a <= {we ? wm[7:6] : 2'b00, 2'b00, col, 2'b00}; s_ba <= {rom, b}; end
                5'd18: begin {s_ras, s_cas, s_we} <= REF; rc <= rc - 5'd1; if (rc <= 5'd1) st <= 5'd0; end   // 3 Takte nach PRE
                5'd25: st <= 5'd18;                                  // alle 8 Takte (75,2 ns)
                default: ;
            endcase
        end
        if (xgo) begin
            {s_ras, s_cas, s_we} <= xwe ? WR : RD;
            if (xwe) begin wn <= 2'd3; s_oe <= 1; end
        end
        if (~ready) begin
            ic <= ic - 15'd1;
            tl <= c_tgl;
            s_a[12:11] <= 2'b11;                                     // DQM hoch, bis der Chip eingerichtet ist (ausser beim MRS)
            if (ic == 15'd190) begin {s_ras, s_cas, s_we} <= PRE; s_a[10] <= 1; end
            if (ic[14:8] == 7'd0 & (ic[7] ^ ic[6]) & ic[3:0] == 4'd0) {s_ras, s_cas, s_we} <= REF;    // acht, bei 176 bis 64
            if (ic == 15'd40) begin {s_ras, s_cas, s_we} <= MRS; s_ba <= 0; s_a <= 13'b000_0_00_011_0_010; end  // CL 3, 4 Teile
            if (ic == 15'd0) ready <= 1;
        end
        if (reset) begin
            ready <= 0; ic <= INITW; st <= 0; wn <= 0; s_oe <= 0; rs <= 0; tl <= 0;
            {s_ras, s_cas, s_we} <= NOP;
        end
    end
endmodule
