# AtariJaguar for MiSTer (beta)

An FPGA core for the Atari Jaguar on the MiSTer (DE10-Nano), by Budfolk. It is a new design, written from the Technical Reference Manual and from
measurements on a real console. It is not based on another Jaguar core. How the rules were found is described in [docs/ORIGIN.md](docs/ORIGIN.md).

**This is a beta.** So far it has run on one MiSTer only. Please report what works and what does not, see "Reporting problems".

## What you need

- MiSTer with a DE10-Nano and **one** SDRAM module of 32 MB or more
- Your own cartridge images. No games, no BIOS and no Atari data are included
- For CD games only: your own Jaguar CD BIOS file and a PC with Python 3

## Installation

### With automatic updates

1. Download [downloader_atarijaguar.ini](downloader/downloader_atarijaguar.ini) and copy it to the top folder of the SD card (`/media/fat/`), next to
   `downloader.ini`.
2. On the MiSTer, open **Scripts** in the main menu and run **update**.
3. The core is now in the `_Console` folder. Every later run of **update** also fetches new versions.
4. Create the folder `/media/fat/games/AtariJaguar/`, put your cartridge images there (`.j64`, `.jag`, `.rom`, `.bin`), start the core and choose
   **Load Cartridge**.

This installs only the core, no games and no BIOS. To stop the updates, delete `downloader_atarijaguar.ini` again.

### By hand

1. Copy `releases/AtariJaguar_YYYYMMDD.rbf` to `/media/fat/_Console/` on the SD card.
2. Create the folder `/media/fat/games/AtariJaguar/` and put your cartridge images there (`.j64`, `.jag`, `.rom`, `.bin`).
3. Start the core from the menu and choose **Load Cartridge**.

The core has its own name and its own folder. It can be installed next to the existing "Jaguar" core and changes nothing there.

Cartridges up to 16 MB work. No boot ROM is needed for cartridges.

If a cartridge file cannot start, the core says so on the screen: the file is larger than 16 MB, or its start address is missing or lies outside
the file. A file that was cut off further back can still start and fail later. If a game crashes, check the size of the file first.

## Homebrew and games you built yourself

A `.j64` file that you built with a homebrew kit is used like any other cartridge: copy it to `games/AtariJaguar/` and load it.
If a kit converts data from a commercial game that you own, the finished `.j64` contains that data. Keep it for yourself and do not pass it on.
The speed setting for the cartridge is read from its header, as on the console.

## CD games

1. Copy your own CD BIOS (exactly 262144 bytes) to `games/AtariJaguar/boot.rom`.
2. Convert the disc image on the PC: `python tools/cdbild.py GAME.cdi`. This writes `GAME.ajc`.
3. Copy the `.ajc` file to `games/AtariJaguar/` and choose **Insert CD**.

If something is missing, the core shows a message on the screen. Only two discs have been tried so far.

## Menu

| Entry | Meaning |
|---|---|
| Load Cartridge | starts a cartridge image |
| Insert CD | starts a converted CD image |
| Region | NTSC (60 Hz) or PAL (50 Hz). Takes effect the next time you load something |
| Speed Display | shows pictures per second and how busy Tom, the blitter and the object processor are, in percent |
| Aspect ratio | original, full screen or your own setting |

"FPS" counts only pictures that differ from the one before. If nothing moves on the screen, the number drops even though the game runs at full speed.

## Controls

D-pad, A, B, C, Option, Pause, and the keypad 0 to 9, `*` and `#`. Define them in the MiSTer menu under "Define joystick buttons".

## Saving

Cartridges with an EEPROM save to `saves/AtariJaguar/`.

## Not tested yet

- **Other SDRAM modules:** the core has run on one MiSTer with one module. Modules with 32 and 64 MB were checked in simulation only, 128 MB not at all.
  At power-on the core makes a short memory test. If it fails, you see "SDRAM TEST FAILED". The test finds a missing, too small or badly seated
  module, but not a module that fails only now and then.
- **Sound under heavy load:** when Jerry plays sound while Tom, the blitter and the 68000 use the bus at the same time, the timing has not been compared
  with the console in every case. If you hear crackling or wrong speed, please report it.
- **Cold start and controls with this version:** starting right after power-on, the joypad and loading a saved game have not been checked by hand with
  this version. If you see "SDRAM TEST FAILED" although your module works with other cores, please report it.
- **Region and Speed Display** switched in the menu while a game runs.

## Known limits

- **Speed:** close to the console but not exact. In a Quake port (700 pictures, a fixed demo) the core was 1.1 to 1.4 % faster than the console.
- **Sound:** the wave table ROM in Jerry belongs to Atari and is not included. The core contains a replacement made from formulas, so programs that use this
  table can sound different.
- **PAL:** checked against calculations and an emulator, not against a PAL console.
- **CD:** no `.cue` images, no discs with more than two sessions, no subcode, no Memory Track.
- **Video:** no scandoubler for VGA monitors yet.

## Reporting problems

Please include:

- date in the file name of the core
- game and version, cartridge or CD
- type and size of your SDRAM module
- region, and HDMI or analog video
- what you did, what happened, and a photo if the picture is wrong

Please do not send game images.

## Building

Quartus Prime Lite 17.0. Open `AtariJaguar.qpf` and compile, or run `quartus_sh --flow compile AtariJaguar`. The result is `output_files/AtariJaguar.rbf`.
`tools/wellen.py` made the replacement wave table (`wave.hex`, `wave.mif`).

Comments in the source are in German for now. Common words: "gemessen" = measured on the console, "ANNAHME" = assumption, "Buch" = the author's own
notes on measurements, "LABBUCH" = the author's lab journal.

`tools/aj.py` is for programmers: it reads and writes memory, shows load figures and presses buttons over ssh while a program runs.

## License

GPL version 3 or later, see [LICENSE](LICENSE). Parts by other authors keep their own terms, see [THIRD-PARTY.md](THIRD-PARTY.md).

This is an unofficial, non-commercial project. It is not made or supported by Atari. Atari and Jaguar are trademarks of their owners.
