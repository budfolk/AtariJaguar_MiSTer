// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Bildtakt fuer eine Meldung, wenn der Jaguar nicht laufen kann: 262 Zeilen zu 1690 Takten (NTSC, 60 Hz, ohne Halbzeile).
module notbild(
    input      clk, an,
    output reg ce, hblank, vblank, hs, vs
);
    reg [10:0] x;
    reg  [8:0] y;
    reg  [1:0] t;
    always @(posedge clk) begin
        t <= t + 2'd1; ce <= t == 2'd0;
        if (x == 11'd1689) begin x <= 0; y <= y == 9'd261 ? 9'd0 : y + 9'd1; end else x <= x + 11'd1;
        if (t == 2'd0) begin
            hblank <= x < 11'd260 | x >= 11'd1660; vblank <= y < 9'd18;
            hs <= x < 11'd125; vs <= y >= 9'd3 & y < 9'd6;
        end
        if (~an) begin x <= 0; y <= 0; t <= 0; ce <= 0; hblank <= 1; vblank <= 1; hs <= 0; vs <= 0; end
    end
endmodule
