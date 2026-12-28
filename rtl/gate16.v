// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Weg von Jerrys Rechenwerk nach aussen: 16 Bit breit, ein Langwort sind zwei Zugriffe am Bus (TRM S. 97, Buch 1.4).
// Quittung x_ack: beim Speichern mit dem ersten Wort, beim Laden mit dem letzten. Zahlen S, PR, PW, Q, L, K, E: docs/ORIGIN.md (eingestellt auf dsp, dspx, dsps86).
module gate16 #(parameter [6:0] S = 7'd1, parameter [6:0] PR = 7'd2, parameter [6:0] PW = 7'd7, parameter [6:0] L = 7'd2,
                parameter [6:0] Q = 7'd6, parameter [6:0] K = 7'd6, parameter [6:0] E = 7'd3)(
    input             clk, reset,
    // Rechenwerk
    input             x_req, x_we,
    input      [23:3] x_a,
    input       [7:0] x_be,
    input      [63:0] x_d,
    output reg        x_ack,
    output            x_st,                       // Speichern laeuft noch: lokale Zugriffe warten
    output reg        x_rvalid,
    output reg [63:0] x_rdata,
    // Bus
    output            m_req, m_keep,              // m_keep: gleich folgt noch ein Zugriff
    output reg        m_we,
    output reg [23:3] m_a,
    output      [7:0] m_be,
    output reg [63:0] m_d,
    input             m_ack, m_rvalid,
    input       [5:0] m_due,
    input      [63:0] rdata
);
    reg         act;                              // Auftrag laeuft
    reg   [7:0] be;
    reg   [3:0] todo;                             // Worte, die noch fehlen
    reg         eins;                             // erstes Wort steht noch aus
    reg   [6:0] st;
    assign x_st = st != 7'd0;
    reg   [6:0] w, k, p;                          // Anlauf, Nachlauf am Bus, Abstand der Worte
    wire  [1:0] ln   = todo[3] ? 2'd0 : todo[2] ? 2'd1 : todo[1] ? 2'd2 : 2'd3;
    wire        last = (todo & (todo - 4'd1)) == 4'd0;
    // Lesedaten: Worte in Reihenfolge {letztes, Platz}, fertige Werte, Faelligkeit in Jaguar-Zeit
    reg   [2:0] f0, f1, f2, f3;
    reg   [2:0] fn;
    reg   [6:0] now, t0, t1;
    reg   [1:0] tn, vn;
    reg  [63:0] bb, v0, v1;
    wire        push = m_ack & ~m_we;
    wire  [2:0] fp   = fn - {2'd0, m_rvalid};
    wire  [6:0] dt   = now - t0;
    wire        pop  = tn != 2'd0 & vn != 2'd0 & ~dt[6];
    wire  [1:0] tp   = tn - {1'b0, pop}, vp = vn - {1'b0, pop};
    reg  [63:0] bn;
    always @* begin
        bn = bb;
        case (f0[1:0])
            2'd0: bn[63:48] = rdata[63:48]; 2'd1: bn[47:32] = rdata[47:32]; 2'd2: bn[31:16] = rdata[31:16]; default: bn[15:0] = rdata[15:0];
        endcase
    end
    assign m_req  = act & w == 7'd0 & p == 7'd0;
    assign m_keep = act | k != 7'd0;
    assign m_be   = be & (8'hC0 >> {ln, 1'b0});
    wire        neu = x_req & ~x_ack & ~act & (x_we | tn < 2'd2);
    always @(posedge clk) begin
        now <= now + 7'd1; x_ack <= m_ack & (m_we ? eins : last);
        if (w != 7'd0) w <= w - 7'd1;
        if (k != 7'd0) k <= k - 7'd1;
        if (p != 7'd0) p <= p - 7'd1;
        if (m_ack & m_we & eins) st <= E; else if (st != 7'd0) st <= st - 7'd1;
        if (neu) begin
            act <= 1; eins <= 1; be <= x_be; m_we <= x_we; m_a <= x_a; m_d <= x_d; w <= S;
            todo <= {|x_be[7:6], |x_be[5:4], |x_be[3:2] & ~(x_we & x_be == 8'h3C), |x_be[1:0]};     // Langwort auf Adresse 2: nur ein Wort (Buch 14.1, em S43)
        end
        if (m_ack) begin
            todo[2'd3 - ln] <= 0; k <= m_we ? K : 7'd0; eins <= 0;
            if (last) act <= 0;
            p <= m_we ? (last ? Q : PW) - 7'd1 - {6'd0, m_a[23]} : last ? 7'd4 + {6'd0, m_a[23]} : {1'b0, m_due} + PR;
        end
        // Lesedaten
        if (m_rvalid) begin f0 <= f1; f1 <= f2; f2 <= f3; bb <= bn; end
        if (push) case (fp)
            3'd0: f0 <= {last, ln}; 3'd1: f1 <= {last, ln}; 3'd2: f2 <= {last, ln}; default: f3 <= {last, ln};
        endcase
        fn <= fp + {2'd0, push};
        if (pop) begin t0 <= t1; v0 <= v1; x_rdata <= v0; end
        if (push & last) begin if (tp == 2'd0) t0 <= now + {1'b0, m_due} + L; else t1 <= now + {1'b0, m_due} + L; end
        tn <= tp + {1'b0, push & last};
        if (m_rvalid & f0[2]) begin if (vp == 2'd0) v0 <= bn; else v1 <= bn; end
        vn <= vp + {1'b0, m_rvalid & f0[2]};
        x_rvalid <= pop;
        if (reset) begin act <= 0; w <= 0; k <= 0; p <= 0; st <= 0; fn <= 0; tn <= 0; vn <= 0; x_rvalid <= 0; x_ack <= 0; now <= 0; end
    end
endmodule
