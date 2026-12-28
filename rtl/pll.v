// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Budfolk
// Takte: 26,59 MHz (Jaguar NTSC), 106,36 MHz (SDRAM-Steuerung) und derselbe Takt verschoben fuer den Chip.
// Die Namen pll, pll_inst und altera_pll_i braucht sys/sys_top.sdc.
module pll(input refclk, output clk, clk4, clks, locked);
    pll_takte pll_inst(.refclk(refclk), .clk(clk), .clk4(clk4), .clks(clks), .locked(locked));
endmodule

module pll_takte(input refclk, output clk, clk4, clks, locked);
    altera_pll #(.fractional_vco_multiplier("true"), .reference_clock_frequency("50.0 MHz"), .operation_mode("direct"),
                 .number_of_clocks(3), .pll_type("General"), .pll_subtype("General"),
                 .output_clock_frequency0("26.590906 MHz"),  .phase_shift0("0 ps"), .duty_cycle0(50),
                 .output_clock_frequency1("106.363624 MHz"), .phase_shift1("0 ps"), .duty_cycle1(50),
                 .output_clock_frequency2("106.363624 MHz"), .phase_shift2(`SDRAM_PHASE), .duty_cycle2(50))
        altera_pll_i(.refclk(refclk), .rst(1'b0), .outclk({clks, clk4, clk}), .locked(locked), .fboutclk(), .fbclk(1'b0));
endmodule
