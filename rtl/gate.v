// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Weg des Rechenwerks nach aussen: ein Auftrag zugleich, der naechste fruehestens 4 Takte spaeter; Lesedaten in Jaguar-Zeit.
// Quellen: docs/ORIGIN.md (abgeleitet aus Buch 1.4 bis 1.8 und den Messreihen gdram2 bis gdram4).
module gate(
    input             clk, reset,
    // Rechenwerk
    input             x_req,
    output            x_ack, x_acc,
    output reg        x_rvalid,
    output reg [63:0] x_rdata,
    input             x_we,
    // Bus
    output            m_req,
    input             m_ack, m_rvalid,
    input       [5:0] m_due,
    input      [63:0] rdata
);
    reg        s1, dn, a1;                        // Auftrag seit einem Takt da / am Bus angenommen
    assign m_req = x_req & s1 & ~dn;
    assign x_ack = a1;
    assign x_acc = dn;
    // Faelligkeit der Lesedaten, bis drei unterwegs
    reg  [5:0] d0, d1, d2;
    reg  [1:0] dn_n;
    reg  [1:0] bn;                                // Werte, die schon da sind
    reg [63:0] b0, b1, b2;
    wire       pop  = dn_n != 2'd0 & d0 <= 6'd1 & (bn != 2'd0 | m_rvalid);
    wire       push = m_ack & ~x_we;
    wire [1:0] np = dn_n - {1'b0, pop};
    wire [1:0] bp = bn - {1'b0, pop & bn != 2'd0};
    function [5:0] dec(input [5:0] x);
        dec = x > 6'd1 ? x - 6'd1 : 6'd1;
    endfunction
    always @(posedge clk) begin
        s1 <= x_req & ~x_ack;
        a1 <= dn & ~a1 & x_req;
        if (m_ack) dn <= 1; else if (a1) dn <= 0;
        x_rvalid <= pop;
        if (pop) x_rdata <= bn != 2'd0 ? b0 : rdata;
        if (pop) begin d0 <= dec(d1); d1 <= dec(d2); end else begin d0 <= dec(d0); d1 <= dec(d1); end
        d2 <= dec(d2);
        if (push) case (np) 2'd0: d0 <= m_due - 6'd1; 2'd1: d1 <= m_due - 6'd1; default: d2 <= m_due - 6'd1; endcase
        dn_n <= np + {1'b0, push};
        if (pop & bn != 2'd0) begin b0 <= b1; b1 <= b2; end
        if (m_rvalid & ~(pop & bn == 2'd0)) begin
            case (bp) 2'd0: b0 <= rdata; 2'd1: b1 <= rdata; default: b2 <= rdata; endcase
            bn <= bp + 2'd1;
        end else bn <= bp;
        if (reset) begin s1 <= 0; dn <= 0; a1 <= 0; x_rvalid <= 0; dn_n <= 0; bn <= 0; end
    end
endmodule
