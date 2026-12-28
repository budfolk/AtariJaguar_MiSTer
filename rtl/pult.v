// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// MiSTer: rechts, links, runter, hoch, dann die Tasten in der Reihenfolge von J1 in AtariJaguar.sv
// (A, B, C, Option, Pause, 1 bis 9, 0, Stern, Raute). Jaguar: Reihenfolge in rtl/jerry.v.
module pult(input [31:0] j, output [20:0] p);
    assign p = {j[8], j[7], j[6], j[5], j[4],  j[11], j[14], j[17], j[20],  j[10], j[13], j[16], j[18],  j[9], j[12], j[15], j[19],
                j[0], j[1], j[2], j[3]};
endmodule
