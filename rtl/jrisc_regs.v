// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Registerbank: zwei Baenke zu 32 Registern, zwei Anschluesse, jeder liest oder schreibt je Takt (TRM: zwei Anschluesse).
module jrisc_regs(
    input             clk, ce,
    input       [5:0] aa, ab,         // {Bank, Nummer}
    input             wa, wb,
    input      [31:0] da, db,
    output reg [31:0] qa, qb          // gelesener Wert im Takt danach
);
    (* ramstyle = "M10K, no_rw_check" *) reg [31:0] m[0:63];
    always @(posedge clk) if (ce) begin
        if (wa) begin m[aa] <= da; qa <= da; end else qa <= m[aa];
    end
    always @(posedge clk) if (ce) begin
        if (wb) begin m[ab] <= db; qb <= db; end else qb <= m[ab];
    end
endmodule
