![CranKen](banner.jpg)

# CranKen

A cage-arithmetic puzzle for [Playdate](https://play.date), with the digits on the crank. Grids go from 3x3 to 9x9. Every puzzle is generated new and has exactly one solution.

- Get it for Playdate: https://kurbelgeist.itch.io/cranken
- All games: https://kurbelgeist.github.io

## Rules

1. Fill the grid with the digits 1 to N, where N is the grid size.
2. Every row and every column holds each digit once.
3. The digits in each outlined cage reach its target with the operation shown:

| Sign | Meaning |
| --- | --- |
| `+` | The digits add up to the target |
| `-` | The two digits differ by the target |
| `x` | The digits multiply to the target |
| `/` | The larger digit divided by the smaller gives the target |
| `=` | A single cell that holds the target |

## Controls

| Input | On the grid | Choosing a size |
| --- | --- | --- |
| Crank | Change the digit, half a turn each | Change the size |
| D-pad | Move between cells, and down to Quit | Up/down: change the size |
| A | Next digit | Start |
| B | Previous digit | |

The digits wrap round through the empty cell. An unfinished puzzle is saved with its clock when you leave the game.

## Build

Needs the [Playdate SDK](https://play.date/dev/).

```bash
pdc source CranKen.pdx
open CranKen.pdx
```

Tests: `lua tests/test_smoke.lua`

## Code

| File in `source/` | What it does |
| --- | --- |
| `main.lua` | Entry point and update loop |
| `crankken.lua` | Game states, the player's grid, saving and the win check |
| `puzzle_generator.lua` | Latin squares, cages and the check for a single solution |
| `game_input.lua` | Crank and buttons |
| `game_ui.lua` | All drawing |
| `best_times.lua` | Best time per grid size |

## License

MIT, see [LICENSE](LICENSE).
