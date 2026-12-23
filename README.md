# FPGA Galaga

A playable clone of the arcade game *Galaga*, built entirely in hardware on an UPduino v3.1 (Lattice iCE40 UP5K). There is no CPU and no software: every game rule is a state machine or combinational logic written in SystemVerilog. The game is drawn live on a VGA monitor with no framebuffer and played with an NES controller.

Final project for ES 4 (Introduction to Digital Electronics) at Tufts University, Fall 2026.

| Title screen | Round 1 |
|---|---|
| ![Title screen](docs/title_screen.jpg) | ![Round 1 gameplay](docs/round1.jpg) |

## Features

- Five rounds ending in a boss fight
- Two enemy types with different dive patterns and wing-flap animation
- Up to 3 enemies diving at once, steering toward the player and shooting
- A 64x64 boss with 150 health that sways, shoots, and swoops at the ship
- Three lives, with a short invincibility period after each hit
- Score, lives, and round display, plus title, round, game over, and win screens
- Explosions and a scrolling starfield

## How to play

| Button | Action |
|---|---|
| D-pad left / right | Move |
| A | Fire (one shot per press, up to 4 bullets on screen) |
| Start | Start the game, or leave the game over and win screens |
| Select | Skip the current round (debug only) |

To turn off the Select shortcut, set `DEBUG_KEYS` to `1'b0` in `src/top.sv`.

| Round | Enemies |
|---|---|
| 1 | 16 Zako (bees) |
| 2 to 4 | 16 Zako and 16 Goei |
| 5 | Boss |

| Target | Score |
|---|---|
| Zako | 50 |
| Goei | 80 |
| Boss | Sets the score to 99999 |

## Specifications

| Item | Value |
|---|---|
| Video | VGA 640x480 at about 60 Hz, 6-bit color |
| Pixel clock | 25.125 MHz, made from the 12 MHz oscillator with the PLL |
| Game resolution | 320x240 (each game pixel is 2x2 screen pixels) |
| Logic cells | 5,136 of 5,280 (97%) |
| Block RAM | 15 of 30 (50%) |
| Maximum clock speed | 25.74 MHz |

## How it works

![Block diagram](docs/block_diagram.png)

- **Everything runs on one clock.** The pixel clock drives every module, so no signals cross between clock domains.
- **The game updates once per frame.** `frame_tick` pulses just after the last visible line. Objects only move then, so the picture never tears.
- **Pixels are computed live.** `pattern_gen` is a 3-stage pipeline: find which objects cover the pixel, read their sprites, then pick the top layer and its color.
- **Collision hardware is shared.** Instead of checking everything at once, one comparator checks one pair of objects per clock. This saves logic cells, and a frame has 420,000 clocks to work with.
- **The formation is one 32-bit number.** Each enemy is a single alive bit, and its position is calculated from one shared offset.
- **Few sprites cover many angles.** Seven stored dive frames are mirrored to cover all 24 directions.

### Game states

```mermaid
stateDiagram-v2
    [*] --> TITLE
    TITLE --> ROUND_START: Start pressed
    ROUND_START --> PLAY: after 5 s
    PLAY --> ROUND_START: round 1 to 4 cleared
    PLAY --> HIT: hit, lives left
    HIT --> PLAY: after 2 s
    PLAY --> GAME_OVER: hit on last life
    PLAY --> WIN: boss defeated
    GAME_OVER --> TITLE: Start pressed
    WIN --> TITLE: Start pressed
```

### Modules

| Module | Purpose |
|---|---|
| `top.sv` | Connects everything; makes `frame_tick`, the power-on reset, and the final output registers |
| `mypll.sv` | 12 MHz to 25.125 MHz |
| `vga.sv` | Row and column counters, sync signals |
| `nes.sv` | Reads the NES controller |
| `game_fsm.sv` | Game state, lives, and round number |
| `player.sv` | Ship movement and player bullets |
| `formation.sv` | 4x8 enemy grid, sway, and bullet hits |
| `divers.sv` | Dive patterns, enemy bullets, and their collisions |
| `final_boss.sv` | Boss movement, health, bullets, and collisions |
| `explosions.sv` | Enemy explosion animation |
| `score.sv` | 5-digit decimal (BCD) score |
| `text_writer.sv` | Decides what text goes on screen |
| `text_layer.sv` | Draws the text from a tile map and font |
| `pattern_gen.sv` | Picks the color of every pixel |
| `sprite_rom.sv`, `palette.sv` | Small sprites and color lookup |
| `background.sv` | Scrolling starfield |

`bees.sv`, `renderer.sv`, and `final_boss_rom.sv` are earlier versions that the final design does not use.

## Hardware

- UPduino v3.1
- VGA breakout with a 2-bit resistor DAC per color
- NES controller and connector
- VGA monitor
- Jumper wire from the **12M** pin to **pin 20**, which feeds the oscillator to the PLL

| Signal | Pin | Signal | Pin |
|---|---|---|---|
| `clk12` | 20 | `rgb[5]` | 37 |
| `hsync` | 25 | `rgb[4]` | 31 |
| `vsync` | 23 | `rgb[3]` | 35 |
| `nes_clock` | 28 | `rgb[2]` | 32 |
| `latch` | 38 | `rgb[1]` | 27 |
| `data` | 42 | `rgb[0]` | 26 |

All pins are set in `src/upduino.pcf`.

## Build and run

Install [apio](https://github.com/FPGAwars/apio), then:

```bash
git clone https://github.com/anh-to/es4_final.git
cd es4_final/src
apio build
apio upload
```

`apio report` shows the logic cell usage and maximum clock speed. Make sure the maximum speed is above 25.125 MHz, because apio only checks timing against 12 MHz.

## Tests

Run these from the top folder with [Icarus Verilog](https://github.com/steveicarus/iverilog):

```bash
iverilog -g2012 -o fsm.out sim/game_fsm_tb.sv src/game_fsm.sv && vvp fsm.out
iverilog -g2012 -o boss.out sim/final_boss_tb.sv src/final_boss.sv && vvp boss.out
iverilog -g2012 -s nes_tb -o nes.out src/nes_tb.sv src/nes_check.sv src/nes.sv && vvp nes.out
```

| Test | Covers |
|---|---|
| `game_fsm_tb.sv` | 41 checks on game states, lives, invincibility, and winning |
| `final_boss_tb.sv` | 17 checks on boss movement, bullets, damage, and defeat |
| `nes_tb.sv` | Reading a simulated controller |

`src/player_tb.sv` was written for an earlier version of `player.sv` and no longer compiles.

## Repository layout

```
src/    SystemVerilog, sprite and font data (.mem), pin file, apio.ini
sim/    testbenches for the game states and the boss
docs/   images for this README
```

## Known limitations

- The chip is nearly full, so only 2 explosions and 2 boss bullets can appear at once.
- Rounds 2 to 4 are identical.
- There is no sound or high score.

Moving the five small sprites from logic cells into block RAM would free up space for new features.

## Team

| Member | Main work |
|---|---|
| Anh To | Game states, score, text and font, final boss, integration |
| Joseph Trinidad | NES controller, player, enemy formation, diving enemies |
| Christopher Mancini | Explosions, sprite and palette lookup, starfield |
| Bryan Li | First versions of the boss and the pattern generator |

## Credits

- The VGA, PLL, and NES controller modules are adapted from ES 4 Lab 7.
- Player, enemy, and explosion sprites come from a Galaga sprite sheet on [spriters-resource.com](https://www.spriters-resource.com).
- The font is based on the public domain [font8x8_basic](https://github.com/dhepper/font8x8) by Daniel Hepper, with some letters redrawn.

