# Where the rules in this core come from

## Sources used

- **Atari Jaguar Technical Reference Manual**, revision 8 (2001). Only read, not included.
- **Measurements on a real console** (NTSC): small test programs for timing, bus sharing, blitter, object processor, interrupts, sound, EEPROM and the
  CD drive. Where a measurement and the manual disagree, the measurement wins.
- **The author's notes and instruction overview** on these measurements ("Buch" in the source comments).
- **The author's own emulator**, used as a finished program to compare pictures and sound. Its source code was not read for this core.
- **SDRAM data sheets** from Winbond and Alliance for the memory timing.
- **The CD BIOS running in the simulator**: some answers of the drive were worked out from what the BIOS asks for.

## Sources not used

No Atari netlists, no HDL code of another Jaguar core and no emulator source code were opened while this core was written.

Two things should be said openly:

- The author's notes contain some lines marked as coming from Atari's netlists. These lines were filtered out while reading and were not used.
- One table about cartridge timing was seen whose source line also names another MiSTer core. It was not used. The cartridge timing comes from measurements.

## How sure the rules are

- "gemessen" in the source: measured on the console.
- "abgeleitet" (derived): the measurements give only totals. The split into single clock cycles was chosen so that all totals fit. The real chip may work
  differently inside.
- "ANNAHME": an assumption, not checked on the console.

Examples of assumptions: rounding of some CRY colours, some limits in read-modify-write objects, video blanking values for PAL, seek time of the CD drive,
and some EEPROM commands.

## Known differences from the console

- Very short 68000 loops run too fast while Jerry reads memory without a pause.
- The 68000 is about half as fast as on the console while Tom and Jerry both store without a pause.
- PAL uses the same clock as NTSC; the difference is about 0.01 %.
