// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Lokales RAM, nur Langworte, ein Anschluss.
module jrisc_ram #(parameter AW = 10)(
    input               clk, ce,
    input      [AW-1:0] a,
    input               we,
    input        [31:0] d,
    output reg   [31:0] q
);
    (* ramstyle = "M10K, no_rw_check" *) reg [31:0] m[0:(1<<AW)-1];
    always @(posedge clk) if (ce) begin
        if (we) m[a] <= d;
        q <= m[a];                       // beim Schreiben egal: niemand benutzt den Wert
    end
endmodule
