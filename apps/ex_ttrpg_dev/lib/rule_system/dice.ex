defmodule ExTTRPGDev.RuleSystem.Dice do
  @moduledoc """
  A dice value: a pool of dice terms, whose summed roll is multiplied by
  `multiplier` and then offset by `modifier`.

      total = sum(rolls) * multiplier + modifier

  `terms` is a list of `{count, sides}` pairs: `2d6 + 1d8` is
  `[{2, 6}, {1, 8}]`. Terms are kept merged (one per die size) and ordered
  by size, so equal pools are equal structs.

  Dice values are what formula nodes produce with `dice(count, sides)` (see
  `ExTTRPGDev.RuleSystem.Expression`), and what mapping steps produce from
  dice notation. They are written in standard notation: the terms joined
  by `+`, then `*multiplier` when it isn't 1 (with the terms in parentheses
  if there is more than one), then a signed `modifier` when it isn't 0.

      iex> alias ExTTRPGDev.RuleSystem.Dice
      iex> to_string(%Dice{terms: [{2, 6}], modifier: 3})
      "2d6+3"
      iex> to_string(%Dice{terms: [{2, 6}, {1, 8}], modifier: 3})
      "2d6+1d8+3"
      iex> to_string(%Dice{terms: [{5, 4}], multiplier: 10})
      "5d4*10"
      iex> to_string(%Dice{terms: [{1, 4}, {1, 6}], multiplier: 10})
      "(1d4+1d6)*10"

  The same notation is accepted by `parse/1`, so a static dice string
  (`"1d8"`) and a computed dice value are interchangeable wherever a roll
  takes dice. Dice values encode to JSON as their notation string.

  ## Arithmetic

  `add/2` and `multiply/2` follow `DiceLib.Dice`'s algebra: integers
  offset the modifier, dice of the same multiplier pool, and a positive
  integer scales the rolled total. Anything else is an error.

  ## dice_lib

  Parsing, printing, rolling and arithmetic are `DiceLib.Dice`'s; this
  module converts to and from it. It keeps its own struct because
  resolved character state holds it, so dice_lib's can change without
  changing what this library returns.
  """

  alias DiceLib.Dice, as: LibDice

  @enforce_keys [:terms]
  defstruct [:terms, modifier: 0, multiplier: 1]

  @type term_pair :: {non_neg_integer(), pos_integer()}

  @type t :: %__MODULE__{
          terms: [term_pair(), ...],
          modifier: integer(),
          multiplier: pos_integer()
        }

  @doc """
  Builds a dice value of `count` dice with `sides` sides.

  `count` may be zero (a formula like `dice(class_level, 6)` resolves for
  characters without the class too); `sides` must be at least 1.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.Dice.new(3, 6)
      {:ok, %ExTTRPGDev.RuleSystem.Dice{terms: [{3, 6}]}}

      iex> ExTTRPGDev.RuleSystem.Dice.new(2.5, 6)
      {:error, "dice count must be a non-negative integer, got: 2.5"}

  """
  @spec new(term(), term()) :: {:ok, t()} | {:error, String.t()}
  def new(count, sides), do: count |> LibDice.new(sides) |> from_lib()

  @doc """
  Parses dice notation into a dice value. A `%Dice{}` is returned as-is, so
  callers can accept either form.

  A term's count may be omitted (`"d8"` is `"1d8"`). Terms of the same size
  are merged (`"1d6+1d6"` is `"2d6"`).

  ## Examples

      iex> ExTTRPGDev.RuleSystem.Dice.parse("2d6+3")
      {:ok, %ExTTRPGDev.RuleSystem.Dice{terms: [{2, 6}], modifier: 3}}

      iex> ExTTRPGDev.RuleSystem.Dice.parse("1d8+2d6-1")
      {:ok, %ExTTRPGDev.RuleSystem.Dice{terms: [{2, 6}, {1, 8}], modifier: -1}}

      iex> ExTTRPGDev.RuleSystem.Dice.parse("d8")
      {:ok, %ExTTRPGDev.RuleSystem.Dice{terms: [{1, 8}]}}

      iex> ExTTRPGDev.RuleSystem.Dice.parse("5d4*10")
      {:ok, %ExTTRPGDev.RuleSystem.Dice{terms: [{5, 4}], multiplier: 10}}

      iex> ExTTRPGDev.RuleSystem.Dice.parse("2d")
      {:error, "invalid dice notation: \\"2d\\""}

  """
  @spec parse(t() | String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(%__MODULE__{} = dice), do: {:ok, dice}
  def parse(notation), do: notation |> LibDice.parse() |> from_lib()

  @doc "Same as `parse/1` but raises `ArgumentError` on invalid notation."
  @spec parse!(t() | String.t()) :: t()
  def parse!(notation) do
    case parse(notation) do
      {:ok, dice} -> dice
      {:error, message} -> raise ArgumentError, message
    end
  end

  @doc """
  Adds two values, at least one of them dice. See the moduledoc for which
  combinations are defined.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.Dice
      iex> Dice.add(%Dice{terms: [{1, 6}]}, %Dice{terms: [{2, 6}], modifier: 1})
      {:ok, %Dice{terms: [{3, 6}], modifier: 1}}
      iex> Dice.add(%Dice{terms: [{2, 6}]}, %Dice{terms: [{1, 8}]})
      {:ok, %Dice{terms: [{2, 6}, {1, 8}]}}
      iex> Dice.add(%Dice{terms: [{1, 6}]}, 2)
      {:ok, %Dice{terms: [{1, 6}], modifier: 2}}
      iex> Dice.add(%Dice{terms: [{1, 6}], multiplier: 10}, %Dice{terms: [{1, 6}]})
      {:error, "cannot add 1d6*10 and 1d6: dice must have the same multiplier"}

  """
  @spec add(t() | integer(), t() | integer()) :: {:ok, t()} | {:error, String.t()}
  def add(a, b), do: LibDice.add(to_lib(a), to_lib(b)) |> from_lib()

  @doc """
  Multiplies a dice value's rolled total by a positive integer.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.Dice
      iex> Dice.multiply(%Dice{terms: [{1, 4}], modifier: 1}, 10)
      {:ok, %Dice{terms: [{1, 4}], multiplier: 10, modifier: 10}}
      iex> Dice.multiply(%Dice{terms: [{1, 4}]}, %Dice{terms: [{1, 4}]})
      {:error, "cannot multiply 1d4 by 1d4: dice can only be multiplied by a positive integer"}

  """
  @spec multiply(t() | integer(), t() | integer()) :: {:ok, t()} | {:error, String.t()}
  def multiply(a, b), do: LibDice.multiply(to_lib(a), to_lib(b)) |> from_lib()

  @doc """
  Rolls a dice value (or dice notation).

  Returns the individual die results (`:rolls`, every term's dice in term
  order), the same results grouped by term (`:rolls_by_term`, each with its
  term's notation), and the total after the multiplier and modifier.

  Raises `ArgumentError` on invalid notation.

  ## Examples

      iex> :rand.seed(:exsplus, 1337)
      iex> ExTTRPGDev.RuleSystem.Dice.roll("3d8+2")
      %{rolls: [4, 8, 5], rolls_by_term: [%{dice: "3d8", rolls: [4, 8, 5]}], total: 19}

      iex> ExTTRPGDev.RuleSystem.Dice.roll(%ExTTRPGDev.RuleSystem.Dice{terms: [{0, 6}], modifier: 1})
      %{rolls: [], rolls_by_term: [%{dice: "0d6", rolls: []}], total: 1}

  """
  @spec roll(t() | String.t()) :: %{
          rolls: [pos_integer()],
          rolls_by_term: [%{dice: String.t(), rolls: [pos_integer()]}],
          total: integer()
        }
  def roll(dice), do: dice |> to_lib() |> LibDice.roll()

  @doc false
  @spec to_lib(term()) :: term()
  def to_lib(%__MODULE__{terms: terms, modifier: modifier, multiplier: multiplier}),
    do: %LibDice{terms: terms, modifier: modifier, multiplier: multiplier}

  def to_lib(other), do: other

  defp from_lib({:ok, %LibDice{terms: terms, modifier: modifier, multiplier: multiplier}}),
    do: {:ok, %__MODULE__{terms: terms, modifier: modifier, multiplier: multiplier}}

  defp from_lib({:error, _message} = error), do: error

  defimpl String.Chars do
    def to_string(dice), do: dice |> ExTTRPGDev.RuleSystem.Dice.to_lib() |> Kernel.to_string()
  end

  defimpl Jason.Encoder do
    def encode(dice, opts), do: Jason.Encode.string(to_string(dice), opts)
  end
end
