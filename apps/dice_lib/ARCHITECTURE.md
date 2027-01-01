# Architecture

## Overview

`dice_lib` is a small, single-concern Elixir library for rolling tabletop RPG dice. It is published to [Hex.pm](https://hex.pm) and consumed as a dependency by other TTRPG Elixir projects. It lives in the ex_ttrpg_dev umbrella (`apps/dice_lib`) but is released on its own.

## Module Structure

```
lib/
├── dice_lib.ex       # DiceLib — the entrypoint: roll/1, roll/2 with options
├── parsing.ex        # DiceLib.Parsing — "XdY" notation to {count, sides}
├── basic.ex          # DiceLib.Basic — rolling dice
├── options.ex        # DiceLib.Options — per-die roll options
└── dice.ex           # DiceLib.Dice — dice values: notation, totals, arithmetic
```

### `DiceLib`

The entrypoint. `roll/1` rolls a spec (`"3d8"` or `{3, 8}`) and returns the die results; `roll/2` does the same, then applies options (`DiceLib.Options`).

### `DiceLib.Parsing`

Validates `XdY` notation and parses it into a `{number_of_dice, sides}` die spec.

### `DiceLib.Basic`

Rolls dice. The pipeline:

```
string input
    └─► Parsing.parse_roll_spec!/1  — validates and splits into {count, sides}
    └─► roll/1, roll/2              — dispatches to roll_d/1 for each die
    └─► roll_d/1                    — single die roll via :rand.uniform/1
```

| Function | Input | Output |
|---|---|---|
| `roll/1` | `"NdM"` string or `{count, sides}` | `[integer]` |
| `roll/2` | `count, sides` integers | `[integer]` |
| `multi_roll!/1` | list of strings or tuples | `[{spec, [integer]}]` |
| `roll_d/1` | sides integer | integer |

Zero dice roll none (`[]`).

### `DiceLib.Options`

Options applied to one spec's die results, in this order: `reroll` (reroll dice showing the given values), `die_mod` (add to each die), `drop_lowest` (drop the lowest n dice, keeping roll order).

### `DiceLib.Dice`

A dice value: a pool of `{count, sides}` terms, a `multiplier` and a flat `modifier` (`2d6+1d8+3`, `5d4*10`). Parses and prints its own notation, rolls to die results plus a total, and adds and multiplies (`add/2`, `multiply/2`). Independent of the `XdY` pipeline above except for rolling each term with `Basic.roll/2`.

Its `modifier` is added once, to the total; `Options`' `die_mod` is added to each die. The two are documented side by side in its moduledoc.

## Testing Strategy

- `ExUnit`, with doctests embedded in `@doc` blocks, plus test files for behaviour across modules
- Doctests seed `:rand` with `:exsplus` + a fixed value to produce deterministic results
- No mocking; randomness is controlled via seeding

## Dependencies

| Dep | Purpose | Env |
|---|---|---|
| `ex_doc` | Documentation generation for Hex publish | `:dev` only |

dice_lib has no runtime dependencies.

## Dice Notation

`DiceLib`, `Parsing` and `Basic` take `NdM`, where `N` is the number of dice and `M` is the number of sides (e.g. `"3d8"`, `"1d20"`); per-die adjustments are given as options, not in the notation.

`DiceLib.Dice` takes fuller notation: terms joined by `+` (`2d6+1d8`, count optional as in `d8`), an optional `*multiplier` (`5d4*10`, or `(1d4+1d6)*10` for a pool), and an optional signed modifier (`+3`, `-1`).
