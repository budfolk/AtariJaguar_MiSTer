// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Spielstand auf der SD-Karte: ein Sektor (512 Byte), die ersten 128 Byte sind das EEPROM, hoeheres Byte zuerst. Der MiSTer haengt die
// Datei saves/AtariJaguar/SPIEL.sav am Ende des Ladens ein. Gesichert wird von selbst, 0,6 s nach dem letzten Schreiben.
module sicher(
    input             clk, an,
    input             d_on,                       // Modul wird geladen
    input             ein, ro, voll,              // Datei eingehaengt / nur lesbar / nicht leer
    output            wart,                       // Jaguar noch nicht starten
    output reg        rd, wr,
    input             ack, bwe,
    input       [7:0] ba,
    input      [15:0] bd,
    output     [15:0] bq,
    // EEPROM
    input             neu,
    output reg        e_we,
    output      [5:0] e_a,
    output reg [15:0] e_d,
    input      [15:0] e_q
);
    reg         d_o, ack_o, da, lad, off;         // Datei beschreibbar, Laden steht an, Aenderungen offen
    reg   [6:0] l;                                // leeren: 64 Worte
    reg  [25:0] w;
    reg   [5:0] a;
    assign wart = lad | ~l[6];
    assign e_a  = e_we ? a : ba[5:0];
    assign bq   = ba[7:6] == 2'd0 ? {e_q[7:0], e_q[15:8]} : 16'hFFFF;
    always @(posedge clk) begin
        d_o <= d_on; ack_o <= ack; e_we <= 0;
        if (~&w) w <= w + 26'd1;
        if (~l[6]) begin l <= l + 7'd1; e_we <= 1; a <= l[5:0]; e_d <= 16'hFFFF; end
        else if (lad & ack & bwe & ba[7:6] == 2'd0) begin e_we <= 1; a <= ba[5:0]; e_d <= {bd[7:0], bd[15:8]}; end
        // Laden: Auftrag halten, bis der MiSTer zugreift. Kommt er 2,5 s nicht, ohne Spielstand starten und die Datei nicht mehr anfassen
        if (lad) begin
            if (ack) rd <= 0; else if (~ack_o & ~d_on & l[6]) rd <= 1;
            if (ack_o & ~ack) begin lad <= 0; rd <= 0; end
            else if (&w & ~ack) begin lad <= 0; rd <= 0; da <= 0; end
        end else begin
            if (ack) wr <= 0; else if (off & da & w[24] & ~ack_o & ~wr & ~d_on) begin wr <= 1; off <= 0; end
        end
        if (neu) begin off <= 1; w <= 0; end
        if (d_on & ~d_o) begin da <= 0; lad <= 0; off <= 0; l <= 0; rd <= 0; wr <= 0; end
        if (ein) begin da <= ~ro; lad <= voll; w <= 0; end
        if (d_on) w <= 0;
        if (~an) begin da <= 0; lad <= 0; off <= 0; l <= 0; rd <= 0; wr <= 0; w <= 0; e_we <= 0; end
    end
endmodule
