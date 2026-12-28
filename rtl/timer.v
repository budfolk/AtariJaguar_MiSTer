// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Zeitgeber wie in Tom (PIT) und Jerry (JPIT): (N + 1) * (M + 1) Takte je Impuls, N = 0 haelt ihn an, M schreiben beginnt neu (Buch 2b.1, 14.2).
module timer(
    input             clk, reset,
    input             we0, we1,                   // Vorteiler N, Teiler M
    input      [15:0] d,
    output reg        irq,
    output reg [15:0] pc, pd                      // Zaehler
);
    reg [15:0] n, m;
    always @(posedge clk) begin
        irq <= 0;
        if (n != 16'd0) begin
            if (pc != 16'd0) pc <= pc - 16'd1;
            else begin
                pc <= n;
                if (pd != 16'd0) pd <= pd - 16'd1; else begin pd <= m; irq <= 1; end
            end
        end
        if (we0) n <= d;
        if (we1) begin m <= d; if (n != 16'd0) begin pd <= d; pc <= n; end end
        if (reset) begin n <= 0; m <= 0; pc <= 0; pd <= 0; irq <= 0; end
    end
endmodule
