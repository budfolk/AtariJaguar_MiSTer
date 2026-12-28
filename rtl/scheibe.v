// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// CD-Abbild von der SD-Karte (tools/cdbild.py) fuer rtl/butch.v: Verzeichnis beim Einlegen lesen, danach Sektoren in Stuecken zu 4 KB
// vorauslesen. 32 KB Vorrat reichen bei doppelter Geschwindigkeit fuer 90 ms.
module scheibe(
    input             clk, an,
    input             ein, voll,                  // Datei eingehaengt, nicht leer
    output reg        rd,
    output     [31:0] lba,                        // Bloecke zu 512 Byte, je Auftrag acht
    input             ack, bwe,
    input      [10:0] ba,
    input      [15:0] bd,
    output reg        neu,                        // eingelegt oder herausgenommen: neu starten
    output reg        falsch,                     // Datei ist kein umgewandeltes Abbild
    output reg        cd_an,                      // Scheibe liegt im Laufwerk
    input       [7:0] t_a,
    output reg [31:0] t_q,
    input             z_neu, z_pop,
    input      [19:0] z_lba,
    output            z_da,
    output reg [31:0] z_d
);
    wire [15:0] w = {bd[7:0], bd[15:8]};
    reg  [15:0] th[0:255], tl[0:255], dh[0:8191], dl[0:8191];
    reg         kopf, gut, weg, auf, ack_o;       // Verzeichnis kommt / Kennung stimmt / Stueck wegwerfen / Auftrag laeuft
    reg   [2:0] wp;                               // naechstes Stueck im Vorrat
    reg   [3:0] n;                                // volle Stuecke
    reg  [12:0] rp;
    reg  [18:0] st;                               // Stueck auf der Scheibe
    reg         nk, nk2;
    reg  [29:0] la;                               // Langwort auf der Scheibe: Sektor * 588
    wire        fertig = ack_o & ~ack & auf;
    wire        leer = z_pop & &rp[9:0];
    wire  [9:0] tw = ba[10:1] - 10'd128;
    assign lba  = kopf ? 32'd0 : {10'd0, st + 19'd1, 3'd0};
    assign z_da = n != 4'd0;
    always @(posedge clk) begin
        if (ack & bwe & kopf & tw[9:8] == 2'd0) begin if (ba[0]) tl[tw[7:0]] <= w; else th[tw[7:0]] <= w; end
        if (ack & bwe & ~kopf) begin if (ba[0]) dl[{wp, ba[10:1]}] <= w; else dh[{wp, ba[10:1]}] <= w; end
        t_q <= {th[t_a], tl[t_a]}; z_d <= {dh[rp], dl[rp]};
    end
    always @(posedge clk) begin
        ack_o <= ack; nk <= z_neu; nk2 <= nk;
        la <= {z_lba, 9'd0} + {3'd0, z_lba, 6'd0} + {6'd0, z_lba, 3'd0} + {7'd0, z_lba, 2'd0};       // 588 = 512 + 64 + 8 + 4
        if (ack) rd <= 0; neu <= 0;
        if (kopf & ack & bwe & ba == 11'd0) gut <= w == 16'h414A;
        if (kopf & ack & bwe & ba == 11'd1 & w != 16'h4344) gut <= 0;
        if (z_pop) rp <= rp + 13'd1;
        if (fertig) begin
            auf <= 0; weg <= 0;
            if (kopf) begin kopf <= 0; cd_an <= gut; falsch <= ~gut; neu <= 1; end
            else if (~weg) begin wp <= wp + 3'd1; st <= st + 19'd1; end
        end
        n <= n + {3'd0, fertig & ~kopf & ~weg} - {3'd0, leer};
        // naechstes Stueck holen, solange Platz ist
        if (~auf & ~ack & ~ack_o & ~nk & ~nk2 & ~z_neu & (kopf | cd_an & such & n != 4'd8)) begin auf <= 1; rd <= 1; end
        if (nk2) begin such <= 1; n <= 0; wp <= 0; rp <= {3'd0, la[9:0]}; st <= la[28:10]; weg <= auf & ~fertig; end
        if (ein) begin neu <= ~voll; falsch <= 0; kopf <= voll; cd_an <= 0; such <= 0; n <= 0; weg <= 0; gut <= 0; end
        if (~an) begin neu <= 0; falsch <= 0; kopf <= 0; cd_an <= 0; such <= 0; auf <= 0; rd <= 0; n <= 0; weg <= 0; wp <= 0; end
    end
    reg such;                                     // seit dem Einlegen wurde gesucht
endmodule
