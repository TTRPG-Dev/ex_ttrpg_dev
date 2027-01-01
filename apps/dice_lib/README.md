# DiceLib

Rolls tabletop RPG dice. It's generic: nothing in it is specific to one
game's rules.

```elixir
DiceLib.roll("4d6", %{drop_lowest: 1})   #=> [5, 3, 6]

{:ok, dice} = DiceLib.Dice.parse("2d6+1d8+3")
DiceLib.Dice.roll(dice).total            #=> 17
```

- `DiceLib.roll/2` rolls `XdY` notation and returns the die results, with
  per-die options: `reroll`, `die_mod` and `drop_lowest`.
- `DiceLib.Dice` is a dice value: pools of any die sizes, a multiplier and
  a flat modifier (`2d6+1d8+3`, `5d4*10`). It parses and prints its
  notation, rolls to die results and a total, and adds and multiplies.

dice_lib lives in the [ex_ttrpg_dev](https://github.com/TTRPG-Dev/ex_ttrpg_dev)
umbrella (`apps/dice_lib`) and is released on its own.

## Installation

Add `dice_lib` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:dice_lib, "~> 0.3"}
  ]
end
```

Documentation is on [HexDocs](https://hexdocs.pm/dice_lib).
