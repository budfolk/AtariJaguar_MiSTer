# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Budfolk
derive_pll_clocks
derive_clock_uncertainty

# SDRAM am Anschluss. Winbond W9825G6KH A04, Seite 15, langsamste Klasse -75, CL 3: Daten spaetestens 5,4 ns nach dem Takt, Vorlauf 1,5 ns,
# Nachlauf 1,0 ns; Alliance AS4C32M16SB, Seite 21: Daten nur 2,5 ns gehalten. Je Wert gilt der schlechtere Chip.
# ANNAHME: Leitungen auf Platine und Modul 0,6 ns hin und zurueck (Schreiben 0,3 ns).
set q [get_pins -compatibility_mode {*|pll|pll_inst|altera_pll_i|*[2].*|divclk}]
create_generated_clock -name sd_clk -source $q [get_ports SDRAM_CLK]
set_input_delay  -clock sd_clk -max 6.0 [get_ports {SDRAM_DQ[*]}]
set_input_delay  -clock sd_clk -min 2.5 [get_ports {SDRAM_DQ[*]}]
set aus [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nRAS SDRAM_nCAS SDRAM_nWE}]
set_output_delay -clock sd_clk -max 1.8 $aus
set_output_delay -clock sd_clk -min -1.3 $aus
# Der Chip gibt die Daten mit dem Takt vorher aus: Uebernahme an der zweiten Flanke danach (rs[4] in rtl/sdram.v)
set_multicycle_path -setup 2 -from [get_clocks sd_clk] -to [get_clocks {*|pll|pll_inst|altera_pll_i|*[1].*|divclk}]
set_false_path -to [get_ports SDRAM_CKE]
set_false_path -to [get_ports SDRAM_nCS]
if {$::quartus(nameofexecutable) == "quartus_fit"} {
    set a [get_clocks {*|pll|pll_inst|altera_pll_i|*[0].*|divclk}]
    set b [get_clocks {*|pll|pll_inst|altera_pll_i|*[1].*|divclk}]
    set_clock_uncertainty -add -hold 0.7 -from $a -to $b
    set_clock_uncertainty -add -hold 0.7 -from $b -to $a
}
# halt wechselt nur, wenn lange kein Auftrag kommt; die Schreibdaten duerfen sich damit Zeit lassen
set_false_path -from [get_registers {*|lader:lader|halt}] -to [get_registers {*|sdram:mem|wd[*]}]
