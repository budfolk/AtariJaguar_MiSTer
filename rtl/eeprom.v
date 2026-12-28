// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// EEPROM im Modul, 64 Worte (Bauart 93C46), fuer Bestenlisten und Einstellungen. Quellen: docs/ORIGIN.md.
//   $F14800  jeder Zugriff ist ein Takt, beim Schreiben ist Bit 0 das Bit an den Baustein
//   $F15000  jeder Zugriff hebt die Auswahl kurz auf: Befehl zu Ende, neuer beginnt
//   Antwort an Bit 0 von $F14000 (jerry.v)
module eeprom(
    input             clk, reset,
    input             tkt, di, cs,                // Takt mit Bit / Auswahl neu
    output reg        dq,
    output            aus,                        // liest: am Ausgang stehen Daten
    output reg        neu,                        // Inhalt geschrieben
    // zweiter Zugang zum Laden und Sichern, nur solange kein Befehl schreibt
    input             s_we,
    input       [5:0] s_a,
    input      [15:0] s_d,
    output reg [15:0] s_q
);
    reg  [15:0] m[0:63];
    reg  [15:0] q;
    reg   [4:0] n;                                // Bits seit dem Startbit (9 = Befehl vollstaendig)
    reg   [7:0] bf;                               // Befehl ohne Startbit: Art, Adresse
    reg  [15:0] sr;
    reg         an, les, frei, wr, alle;          // Befehl laeuft, liest, Schreiben erlaubt, schreibt gerade, alle Worte
    reg   [1:0] ld;                               // naechstes Wort holen
    reg   [5:0] a;
    wire  [7:0] b1  = {bf[6:0], di};
    wire        dat = bf[7:6] == 2'b01 | bf[7:4] == 4'b0001;              // WRITE, WRAL: 16 Bit folgen
    wire        voll = n == 5'd25;
    assign aus = les;
    integer i;
    initial for (i = 0; i < 64; i = i + 1) m[i] = 16'hFFFF;
    always @(posedge clk) begin
        if (s_we) m[s_a] <= s_d; else if (wr) m[a] <= sr;
        q <= m[a]; s_q <= m[s_a];
    end
    always @(posedge clk) begin
        neu <= 0; ld <= {ld[0], 1'b0};
        if (ld[1]) sr <= q;
        if (wr) begin
            a <= a + 6'd1;
            if (~alle | a == 6'd63) begin wr <= 0; neu <= 1; end
        end
        if (cs) begin
            an <= 0; les <= 0; n <= 0; dq <= 1;                           // DQ = 1: bereit. Die Schreibdauer ist nicht nachgebildet
            if (an & frei & (dat & voll | n == 5'd9 & (bf[7:6] == 2'b11 | bf[7:4] == 4'b0010))) begin
                wr <= 1; alle <= bf[7:6] == 2'b00; a <= bf[7:6] == 2'b00 ? 6'd0 : bf[5:0];
                if (~dat) sr <= 16'hFFFF;                                 // ERASE, ERAL
            end
            if (an & n == 5'd9 & bf[7:6] == 2'b00) begin if (bf[5:4] == 2'b11) frei <= 1; if (bf[5:4] == 2'b00) frei <= 0; end
        end else if (tkt) begin
            if (~an) begin if (di) begin an <= 1; n <= 5'd1; end end
            else if (n < 5'd9) begin
                bf <= b1; n <= n + 5'd1;
                if (n == 5'd8 & b1[7:6] == 2'b10) begin les <= 1; dq <= 0; a <= b1[5:0]; ld <= 2'b01; n <= 5'd9; end
            end else if (les) begin
                dq <= sr[15]; sr <= sr << 1; n <= n == 5'd24 ? 5'd9 : n + 5'd1;
                if (n == 5'd24) begin a <= a + 6'd1; ld <= 2'b01; end     // weiterlesen: naechstes Wort
            end else if (n != 5'd25) begin sr <= {sr[14:0], di}; n <= n + 5'd1; end
        end
        if (reset) begin an <= 0; les <= 0; frei <= 0; wr <= 0; n <= 0; dq <= 1; ld <= 0; end
    end
endmodule
