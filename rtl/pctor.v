// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Zugriffe des PC (mister/melder.v) auf den Bus des Jaguars, am Platz des 68000: nur, wenn der gerade nichts will. Er wartet dann kurz mit.
// Ohne Auftrag vom PC geht alles unveraendert durch.
module pctor(
    input             clk, reset,
    // 68000
    input             c_req, c_we,
    input      [23:3] c_a,
    input       [7:0] c_be,
    input      [63:0] c_d,
    output            c_ack, c_rvalid,
    // PC: req halten bis fertig
    input             p_req, p_we,
    input      [23:3] p_a,
    input       [7:0] p_be,
    input      [63:0] p_d,
    output reg        p_fertig,
    output reg [63:0] p_q,
    // Bus
    output            k_req, k_we,
    output     [23:3] k_a,
    output      [7:0] k_be,
    output     [63:0] k_d,
    input             k_ack, k_rvalid,
    input      [63:0] rdata
);
    reg  mein, da;                                // Platz gehoert dem PC / Auftrag angenommen, Lesewert fehlt noch
    reg  offen;                                   // Lesewert des 68000 ist noch unterwegs
    assign k_req = mein ? ~da : c_req;
    assign k_we  = mein ? p_we : c_we;
    assign k_a   = mein ? p_a : c_a;
    assign k_be  = mein ? p_be : c_be;
    assign k_d   = mein ? p_d : c_d;
    assign c_ack = k_ack & ~mein;
    assign c_rvalid = k_rvalid & ~mein;
    always @(posedge clk) begin
        p_fertig <= 0;
        if (c_ack & ~c_we) offen <= 1; else if (c_rvalid) offen <= 0;
        if (~mein) begin if (p_req & ~p_fertig & ~c_req & ~offen) begin mein <= 1; da <= 0; end end
        else if (~da) begin
            if (k_ack) begin da <= 1; if (p_we) begin mein <= 0; p_fertig <= 1; end end
        end else if (k_rvalid) begin mein <= 0; p_fertig <= 1; p_q <= rdata; end
        if (reset) begin mein <= 0; da <= 0; offen <= 0; p_fertig <= 0; end
    end
endmodule
