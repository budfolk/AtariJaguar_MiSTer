// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// 68000 an Toms Bus. Der Prozessor selbst ist fx68k (Jorge Cwik, GPL 3), hier als fertiges Teil benutzt; diese Datei ist nur der Anschluss.
// Er laeuft mit dem halben Takt (Buch 7): enPhi1 und enPhi2 wechseln sich ab. Quellen: docs/ORIGIN.md.
module cpu #(parameter [5:0] VOR = 6'd1, parameter [5:0] SCHR = 6'd4, parameter [5:0] SEITE = 6'd1)(
    input             clk, reset,
    input             irq,                        // Tom meldet eine Unterbrechung
    // Teilnehmer 3 an Toms Bus
    output            k_req, k_we,
    output     [23:3] k_a,
    output      [7:0] k_be,
    output     [63:0] k_d,
    input             k_ack, k_rvalid,
    input       [5:0] k_due,                      // mit k_ack: so viele Takte spaeter gelten die Lesedaten
    input      [63:0] rdata
);
    reg         ph, dt, got, wr, lauf;            // lauf: Auftrag ist am Bus angenommen
    reg   [5:0] n;                                // Takte bis zur Quittung
    reg   [1:0] nach;                             // seit der Quittung vergangen
    reg  [15:0] q;
    wire        as_n, lds_n, uds_n, rw;
    wire  [2:0] fc;
    wire [15:0] d;
    wire [23:1] a;
    wire        ack7 = &fc;                       // Annahme einer Unterbrechung: immer Vektor $40 (TRM, Liste der Fehler, Nr. 7)
    wire        zyk  = ~as_n & ~(uds_n & lds_n);
    // Kommen Lesedaten einmal spaeter als am Jaguar (Rueckstand am SDRAM), steht der 68000 so lange still
    wire        halt = dt & nach == 2'd2 & ~got;
    assign k_req = zyk & ~ack7 & ~lauf & ~reset;
    assign k_we  = ~rw;
    assign k_a   = a[23:3];
    assign k_be  = {~uds_n, ~lds_n, 6'd0} >> {a[2:1], 1'b0};
    assign k_d   = {4{d}};
    // Ein Auftrag endet, wenn beide Datentore zu sind, nicht erst mit /AS: tas liest und schreibt unter einem /AS (68000-Busbeschreibung)
    always @(posedge clk) begin
        if (~halt) ph <= ~ph;
        if (dt & nach != 2'd2) nach <= nach + 2'd1;
        if (n != 6'd0) begin n <= n - 6'd1; if (n == 6'd1) dt <= 1; end
        if (k_ack) begin lauf <= 1; wr <= ~rw; got <= ~rw; n <= rw ? k_due - VOR - 6'd1 + (a[23:20] != 4'hF & k_due > 6'd5 ? SEITE : 6'd0) : a[23:16] == 8'hF0 | ~a[23] & k_due <= 6'd5 ? SCHR - 6'd2 : SCHR + 6'd2; end   // SEITE: neue DRAM-Seite (Buch 7.1) und Modul (w68u.s);
        // Speichern: neue Seite zwei Takte mehr, Jerry auch, offene und Toms Register zwei weniger (gemessen, w68b.s, w68t.s, w68u.s); Modul und CD wie Jerry ANNAHME
        if (k_rvalid) begin got <= 1; q <= rdata[{~a[2:1], 4'd0} +: 16]; end
        if (zyk & ack7 & ~lauf) begin lauf <= 1; got <= 1; q <= 16'h0040; n <= 6'd2; end
        if (as_n | uds_n & lds_n) begin lauf <= 0; dt <= 0; nach <= 0; n <= 0; got <= 0; end
        if (reset) begin ph <= 0; dt <= 0; got <= 0; lauf <= 0; n <= 0; nach <= 0; end
    end
    fx68k m68k(.clk(clk), .HALTn(1'b1), .extReset(reset), .pwrUp(reset), .enPhi1(~ph & ~halt), .enPhi2(ph & ~halt),
        .eRWn(rw), .ASn(as_n), .LDSn(lds_n), .UDSn(uds_n), .E(), .VMAn(), .FC0(fc[0]), .FC1(fc[1]), .FC2(fc[2]), .BGn(), .oRESETn(), .oHALTEDn(),
        .DTACKn(~dt), .VPAn(1'b1), .BERRn(1'b1), .BRn(1'b1), .BGACKn(1'b1), .IPL0n(1'b1), .IPL1n(~irq), .IPL2n(1'b1), .iEdb(q), .oEdb(d), .eab(a));
endmodule
