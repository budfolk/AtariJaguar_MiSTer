// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Zwei Zeilenpuffer zu 360 Langworten: einen fuellt der Objektprozessor, der andere wird gezeigt und dabei mit BG geloescht.
// Dazu der Zugriff vom Bus (TRM S. 21): Im Puffer der Anzeige gilt waehrend des Zeigens deren Adresse, deshalb gehen Zugriffe dort daneben (Buch 4.9).
module lbuf_bank(input clk, input we, input [9:0] wa, input [15:0] d, input [9:0] ra, output reg [15:0] q);
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] m[0:1023];
    always @(posedge clk) begin
        if (we) m[wa] <= d;
        q <= m[ra];
    end
endmodule

module lbuf(
    input         clk, reset, sel,                // sel: 0 = Puffer A, 1 = Puffer B fuellt der Objektprozessor
    input   [8:0] r_a0, r_a1,                     // RMW
    input         r_e,
    output [15:0] r_q0, r_q1,
    input         w_e0, w_e1,
    input   [8:0] w_a0, w_a1,
    input  [15:0] w_d0, w_d1,
    input   [8:0] v_a,                            // Anzeige
    input         v_on,
    output [31:0] v_q,
    input         c_e0, c_e1,                     // loeschen
    input   [8:0] c_a,
    input  [15:0] bg,
    // Bus, wortweise: p_b Puffer, p_a Wort; Lesewert im Takt danach
    input         p_e, p_we, p_b,
    input   [9:0] p_a,
    input  [15:0] p_d,
    output [15:0] p_q
);
    wire        fu = p_e & p_b == sel, an = p_e & p_b != sel;       // im gefuellten, im gezeigten Puffer
    wire  [8:0] va = an & ~v_on ? p_a[9:1] : v_a;
    // gefuellter Puffer: Der Objektprozessor geht vor, je Bank wartet ein Wort (ANNAHME)
    reg         q0, q1;
    reg   [8:0] qa0, qa1;
    reg  [15:0] qd0, qd1;
    wire        f0 = w_e0 | q0, f1 = w_e1 | q1;
    wire  [8:0] fa0 = w_e0 ? w_a0 : qa0, fa1 = w_e1 ? w_a1 : qa1;
    wire [15:0] fd0 = w_e0 ? w_d0 : qd0, fd1 = w_e1 ? w_d1 : qd1;
    wire  [8:0] fr0 = fu & ~r_e ? p_a[9:1] : r_a0, fr1 = fu & ~r_e ? p_a[9:1] : r_a1;
    // gezeigter Puffer
    wire        g0 = c_e0 | an & p_we & ~p_a[0], g1 = c_e1 | an & p_we & p_a[0];
    wire  [8:0] ga0 = c_e0 ? c_a : va, ga1 = c_e1 ? c_a : va;
    wire [15:0] gd0 = c_e0 ? bg : p_d, gd1 = c_e1 ? bg : p_d;
    reg         pb, pw;
    always @(posedge clk) begin
        if (~w_e0) q0 <= 0;
        if (~w_e1) q1 <= 0;
        if (fu & p_we & ~p_a[0]) begin q0 <= 1; qa0 <= p_a[9:1]; qd0 <= p_d; end
        if (fu & p_we & p_a[0])  begin q1 <= 1; qa1 <= p_a[9:1]; qd1 <= p_d; end
        pb <= p_b; pw <= p_a[0];
        if (reset) begin q0 <= 0; q1 <= 0; end
    end
    wire [15:0] a0, a1, b0, b1;
    lbuf_bank A0(clk, sel ? g0 : f0, {1'b0, sel ? ga0 : fa0}, sel ? gd0 : fd0, {1'b0, sel ? va : fr0}, a0);
    lbuf_bank A1(clk, sel ? g1 : f1, {1'b0, sel ? ga1 : fa1}, sel ? gd1 : fd1, {1'b0, sel ? va : fr1}, a1);
    lbuf_bank B0(clk, sel ? f0 : g0, {1'b0, sel ? fa0 : ga0}, sel ? fd0 : gd0, {1'b0, sel ? fr0 : va}, b0);
    lbuf_bank B1(clk, sel ? f1 : g1, {1'b0, sel ? fa1 : ga1}, sel ? fd1 : gd1, {1'b0, sel ? fr1 : va}, b1);
    assign r_q0 = sel ? b0 : a0;
    assign r_q1 = sel ? b1 : a1;
    assign v_q  = sel ? {a0, a1} : {b0, b1};
    assign p_q  = pb ? (pw ? b1 : b0) : (pw ? a1 : a0);
endmodule
