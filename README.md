# AltairTrisC — Color Tetris for the Altair 8800

A Tetris game in 8080 assembly for the MITS Altair 8800, drawn in **ANSI color** on a VT100-style serial terminal. The whole program is only 3,504 bytes.

This is a port of [Altairtris](https://github.com/phatchman/Altairtris) by Paul Hatchman. The "C" in the name stands for *color*.

![AltairTrisC running on an Altair 8800 Mini, viewed in CoolTerm](docs/screenshot.png)

*Running on an Altair 8800 Mini, with the console shown in CoolTerm.*

## What you need

| Item | Requirement |
| --- | --- |
| Machine | An Altair 8800 (or a clone such as the Altair 8800 Mini), or the SIMH `altairz80` simulator |
| Serial card | MITS **88-SIO** (ports `00h`/`01h`) or **88-2SIO** (ports `10h`/`11h`), chosen with the sense switches (see below) |
| Terminal | VT100/ANSI-compatible with **color** support and at least **24 rows** |
| Memory | About 3.5 KB of RAM starting at address `0000h`. The game keeps its playfield in RAM, so the program must run from RAM, not ROM. |

**Tip for the best look:** a character cell is about twice as tall as it is wide, which stretches the tiles. If your terminal can reduce the line spacing (the screenshot uses 0.5), the tiles look square.

## Choosing the serial card

The game reads the front-panel **sense switches** once, when it starts. Set them **before** you run it:

| Sense switch A8 (bit 0) | Serial card | Ports (status / data) |
| --- | --- | --- |
| 0 (down) | 88-SIO | `00h` / `01h` |
| 1 (up) | 88-2SIO | `10h` / `11h` |

The other sense switches are ignored. The 88-SIO reports its status with inverted (active-low) bits, and the game handles that. If nothing appears on the terminal, check the switch setting first.

## Controls

| Key | Action |
| --- | --- |
| `W` or Up arrow | Rotate clockwise |
| `A` or Left arrow | Move left |
| `D` or Right arrow | Move right |
| `S` or Down arrow | Soft drop |
| `Space` | Hard drop |
| `Esc` | Pause / resume |
| `S` (start screen) | Start the game |
| `Q` (start screen) | Quit |

The score is shown at the top. Soft drops and hard drops score points per row, and clearing lines scores more. The pieces fall faster as you play.

## Running it

### On real hardware

Load `tetrisc.hex` (Intel HEX) or `tetrisc.bin` at address `0000h`, then run from address `0000h`. Set sense switch bit 0 for your serial card (see above), then connect your terminal to that card. The original Altairtris notes that serial speeds of 9600 bps or more work well. The screenshot above was taken at 115200 8-N-1.

### In the simulator

With [SIMH `altairz80`](https://github.com/simh/simh) installed:

```sh
./run.sh            # 88-2SIO (uses run.ini)
./run.sh --88sio    # 88-SIO  (uses run_88sio.ini)
```

If `altairz80` is not on your `PATH`, point the script at it:

```sh
ALTAIRZ80=~/local/bin/altairz80 ./run.sh
```

`run.ini` and `run_88sio.ini` configure an 8080 CPU, a 2 MHz clock to match a real Altair, the sense switches (`d SR`) and the ports of the chosen card. Run the game in a real terminal window that supports ANSI color.

## Building from source

The source is `tetrisc.asm`. Assemble it with [asm8080](https://github.com/begoon/asm8080), which writes both `tetrisc.hex` and `tetrisc.bin`:

```sh
./build.sh
```

If `asm8080` is not on your `PATH`:

```sh
ASM=~/local/bin/asm8080 ./build.sh
```

The `.hex` and `.bin` files in this repository were built with this script.

## What changed from Altairtris

- Targets a bare-metal Altair 8800 (`ORG 0000h`, `HLT` on exit). The CP/M and DAZZLER build options are removed.
- Converted to unconditional Intel-syntax code that assembles with `asm8080`.
- Every piece is drawn as a space on a colored background, with an ANSI color per piece type:

| Piece | Color |
| --- | --- |
| Z | Red |
| S | Green |
| L | Yellow (closest standard ANSI color to orange) |
| J | Blue |
| T | Magenta |
| I | Cyan |
| O | White |

- The arena frame is bright green, cleared rows flash white, and the score is bright cyan.
- Added an on-screen controls and start menu.
- Added support for the 88-SIO as well as the 88-2SIO, selected by the sense switches.

## Credits and license

- Original game and code: [Paul Hatchman](https://github.com/phatchman/Altairtris), MIT license.
- ANSI color port: Roger Meier.

Released under the [MIT License](LICENSE). The license keeps Paul Hatchman's original copyright notice, as the MIT License requires.
