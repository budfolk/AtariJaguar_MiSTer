// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Module ueber 6 MB: Bankregister und Schreibfreigabe wie am GameDrive. Quellen: docs/ORIGIN.md.
//   $F16014  Langwort, lesbar: Nibble k = 1-MB-Bank fuer das Fenster $800000 + k MB, nach dem Einschalten $00543210
//   $F16000  Bit 1: Modulspeicher beschreibbar
// Bei Modulen bis 6 MB (gross = 0) gibt es beides nicht, dort bleibt alles wie am gewoehnlichen Modul.
module mbank(
    input             clk, reset, gross,
    input             cds,                        // Start von CD: bei $800000 liegt Bank 15 (BIOS, mister/lader.v), sonst Bank 14, leer
    input             leer,                       // das BIOS hat sich ausgeschaltet ($DFFF00): der Schacht ist leer
    input             e, we,                      // Zugriffe auf $F10000 bis $F1FFFF, wortweise
    input      [15:1] a,
    input      [15:0] d,
    output            hit,                        // im Takt nach dem Zugriff: q gilt statt Jerrys Wert
    output reg [15:0] q,
    output reg [31:0] bank,
    output            neu,                        // Bankregister wird gerade geschrieben
    output reg        frei                        // Modulspeicher beschreibbar
);
    wire z = gross & e & a[15:5] == 11'b0110_0000_000;       // $F16000 bis $F1601F
    reg  h, lo;
    wire um = cds & leer != lo;
    assign hit = h;
    assign neu = z & we & a[4:2] == 3'd5 | um;
    always @(posedge clk) begin
        h <= z;
        q <= a[4:2] == 3'd5 ? (a[1] ? bank[15:0] : bank[31:16]) : a[4:1] == 4'd0 ? {14'd0, frei, 1'b0} : 16'd0;
        lo <= leer;
        if (um) bank <= {28'hEEE_EEEE, leer ? 4'hE : 4'hF};
        else if (neu) begin if (a[1]) bank[15:0] <= d; else bank[31:16] <= d; end
        if (z & we & a[4:1] == 4'd0) frei <= d[1];
        if (reset) begin bank <= cds ? 32'hEEEE_EEEF : 32'h0054_3210; lo <= 0; frei <= 0; h <= 0; end
    end
endmodule
