// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Rechenwerk: rein kombinatorisch, Ergebnis und Merker (Z, C, N) je Befehl (Buch 2.12, Tabellen jspec, jspec2).
// a = Rs, b = Rd (alter Wert), i = Feld reg1 des Befehls. DSP = 1: Jerrys Befehle an 32, 33, 42, 48, 63.
module jrisc_alu #(parameter DSP = 0)(
    input       [5:0] op,
    input       [4:0] i,
    input      [31:0] a, b,
    input             cin,
    input      [39:0] acc,
    input      [31:0] modmask,        // nur DSP: D_MOD
    output reg [31:0] y,
    output            z, n,
    output reg        c,
    output reg        setf,           // Merker schreiben
    output     [39:0] mac             // neuer Summenwert fuer imultn/imacn
);
    wire [31:0] quick = {26'd0, i == 5'd0, i};                 // 1..32
    wire [31:0] bit1  = 32'd1 << i;
    // Addierer: b + p + ci
    reg  [31:0] p;
    reg         ci;
    always @* begin
        p = a; ci = 0;
        case (op)
        6'd1:            ci = cin;                             // addc
        6'd2, 6'd3, 6'd63: p = quick;                          // addq, addqt, addqmod
        6'd4, 6'd30:     begin p = ~a; ci = 1; end             // sub, cmp
        6'd5:            begin p = ~a; ci = ~cin; end          // subc
        6'd6, 6'd7, 6'd32: begin p = ~quick; ci = 1; end       // subq, subqt, subqmod
        6'd13, 6'd14:    p = bit1;                             // btst, bset
        6'd15:           p = ~bit1;                            // bclr
        6'd31:           begin p = ~{{27{i[4]}}, i}; ci = 1; end // cmpq
        default: ;
        endcase
    end
    wire [32:0] s = {1'b0, b} + {1'b0, p} + {32'd0, ci};

    // Schieber: Rechtsdrehung mit Maske
    wire        byreg = op == 6'd23 || op == 6'd26 || op == 6'd28;      // sh, sha, ror
    wire        neg   = byreg ? a[31] : 1'b0;
    wire        far   = byreg ? (neg ? a[31:5] != 27'h7FFFFFF || a[4:0] == 5'd0 : a[31:5] != 27'd0)
                              : i == 5'd0;                              // Weite 32 und mehr
    wire        left  = op == 6'd24 || ((op == 6'd23 || op == 6'd26) && neg);
    wire  [4:0] rot   = byreg ? a[4:0] : i;                             // shlq: Feld = 32 - n, links n = rechts 32 - n
    wire [63:0] dbl   = {b, b} >> rot;
    wire [31:0] rr    = dbl[31:0];
    wire [31:0] mr    = 32'hFFFFFFFF >> rot;                            // gueltig nach rechts
    wire        sg    = (op == 6'd26 || op == 6'd27) && b[31];
    wire [31:0] shres = left ? ((rot == 5'd0 || far) ? 32'd0 : rr & ~mr)
                             : far ? {32{sg}} : (rr & mr) | ({32{sg}} & ~mr);
    wire        cntc  = (a == 32'd0 || (a[31] && !(a[31:5] != 27'h7FFFFFF || a[4:0] == 5'd0))) ? b[31] : b[0]; // Regel von sh

    // Multiplizierer
    wire        smul  = op != 6'd16;
    wire signed [16:0] ma = {smul & a[15], a[15:0]};
    wire signed [16:0] mb = {smul & b[15], b[15:0]};
    wire signed [33:0] pr = ma * mb;
    assign mac = (op == 6'd20 ? acc : 40'd0) + {{8{pr[31]}}, pr[31:0]};

    // normi: Stelle des hoechsten Bits minus 23, bei 0: -32 (gemessen)
    reg  [31:0] nv;
    reg   [4:0] nb;
    always @* begin
        nv = a; nb = 5'd0;
        if (nv[31:16] != 16'd0) begin nb[4] = 1; nv = nv >> 16; end
        if (nv[15:8] != 8'd0)   begin nb[3] = 1; nv = nv >> 8; end
        if (nv[7:4] != 4'd0)    begin nb[2] = 1; nv = nv >> 4; end
        if (nv[3:2] != 2'd0)    begin nb[1] = 1; nv = nv >> 2; end
        if (nv[1])              nb[0] = 1;
    end
    wire [31:0] mant = {8'd0, 1'b1, a[22:0]};
    reg  [31:0] mir;
    integer k;
    always @* for (k = 0; k < 32; k = k + 1) mir[k] = b[31 - k];

    always @* begin
        y = s[31:0]; c = s[32]; setf = 1;
        case (op)
        6'd0, 6'd1, 6'd2: ;
        6'd3, 6'd7:  setf = 0;
        6'd4, 6'd5, 6'd6, 6'd30, 6'd31: c = ~s[32];
        6'd8:  begin y = 32'd0 - b; c = b != 32'd0; end
        6'd9:  y = a & b;
        6'd10: y = a | b;
        6'd11: y = a ^ b;
        6'd12: begin y = ~b; c = b != 32'd0; end
        6'd13: y = b & bit1;
        6'd14: y = b | bit1;
        6'd15: y = b & ~bit1;
        6'd16: begin y = pr[31:0]; c = cntc; end
        6'd17, 6'd18: begin y = pr[31:0]; c = b[31]; end
        6'd19: begin y = acc[31:0]; setf = 0; end
        6'd20: setf = 0;
        6'd21: setf = 0;
        6'd22: begin y = b[31] ? 32'd0 - b : b; c = b[31]; end
        6'd23, 6'd26: begin y = shres; c = cntc; end
        6'd24: begin y = shres; c = b[31]; end
        6'd25, 6'd27: begin y = shres; c = b[0]; end
        6'd28, 6'd29: begin y = rr; c = b[31]; end
        6'd32: if (DSP) begin y = (s[31:0] & ~modmask) | (b & modmask); c = ~s[32]; end
               else begin y = b[31] ? 32'd0 : (b[15:8] != 8'd0 || b[30:24] != 7'd0) ? 32'd255 : {24'd0, b[7:0]}; c = 0; end
        6'd33: if (DSP) begin y = (b[31:15] == 17'd0 || b[31:15] == 17'h1FFFF) ? b : b[31] ? 32'hFFFF8000 : 32'h7FFF; c = 0; end
               else begin y = b[31] ? 32'd0 : b[30:16] != 15'd0 ? 32'hFFFF : b; c = 0; end
        6'd42: begin y = (acc[39:31] == 9'd0 || acc[39:31] == 9'h1FF) ? b : acc[39] ? 32'h80000000 : 32'h7FFFFFFF; c = 0; end
        6'd48: begin y = mir; c = b[31]; end
        6'd55: begin y = a[31] ? 32'd0 - mant : mant; c = a[31]; end
        6'd56: begin y = a == 32'd0 ? 32'hFFFFFFE0 : {27'd0, nb} - 32'd23; c = cntc; end
        6'd62: begin y = b[31] ? 32'd0 : b[30:24] != 7'd0 ? 32'hFFFFFF : b; c = 0; end
        6'd63: if (DSP) y = (s[31:0] & ~modmask) | (b & modmask);
               else if (i[0]) begin y = {6'd0, b[15:12], 5'd0, b[11:8], 5'd0, b[7:0]}; c = b[31]; end
               else begin y = {16'd0, b[25:22], b[16:13], b[7:0]}; c = 0; end
        default: setf = 0;
        endcase
    end
    assign z = y == 32'd0;
    assign n = y[31];
endmodule
