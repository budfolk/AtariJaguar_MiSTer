// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Dividierwerk: 32/32 ohne Vorzeichen, zwei Bit je Takt, ohne Rueckstellen des Rests (Buch 14.6, cc S15).
// Start im Takt nach der Ausgabe des div (Operanden liegen an), Quotient gueltig 16 Takte spaeter.
module jrisc_div(
    input             clk, ce, reset,
    input             start,
    input             frac,           // DIVCTRL Bit 0: Dividend um 16 Bit geschoben (16.16)
    input      [31:0] num, den,
    output reg        busy,
    output reg        done,           // Quotient liegt in q (bis zum naechsten start)
    output reg [31:0] q,
    output     [31:0] remain
);
    reg  [32:0] r;
    reg  [31:0] d;
    reg   [3:0] n;
    assign remain = r[31:0];
    wire [32:0] r0 = start ? (frac ? {17'd0, num[31:16]} : 33'd0) : r;
    wire [31:0] q0 = start ? (frac ? {num[15:0], 16'd0} : num) : q;
    wire [32:0] dd = {1'b0, start ? den : d};
    wire [32:0] a1 = {r0[31:0], q0[31]};
    wire [32:0] r1 = r0[32] ? a1 + dd : a1 - dd;
    wire [32:0] a2 = {r1[31:0], q0[30]};
    wire [32:0] r2 = r1[32] ? a2 + dd : a2 - dd;
    always @(posedge clk)
        if (reset) begin busy <= 0; done <= 0; n <= 0; end
        else if (ce) begin
            done <= 0;
            if (start) d <= den;
            if (start || busy) begin
                r <= r2;
                q <= {q0[29:0], ~r1[32], ~r2[32]};
                n <= start ? 4'd1 : n + 4'd1;
                busy <= start || n != 4'd15;
                done <= busy && !start && n == 4'd15;
            end
        end
endmodule
