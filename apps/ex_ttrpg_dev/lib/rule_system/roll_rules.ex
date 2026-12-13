defmodule ExTTRPGDev.RuleSystem.RollRules do
  @moduledoc """
  Reads and validates a system's rolls (see "Keys on `"roll"` concepts" in
  `ExTTRPGDev.RuleSystem.Loader`).

  `validate/1` runs when the graph is built, so a crit range that can't be
  read off the roll's dice fails the load instead of a roll at the table.
  The readers assume validated metadata.
  """

  alias ExTTRPGDev.RuleSystem.{Dice, Vocabulary}

  @roll_type Vocabulary.roll_type()
  @crit_range_key Vocabulary.crit_range_key()

  @doc """
  Checks every roll's `crit_range`.

  Returns `:ok`, or `{:error, {:invalid_roll, message}}` for the first
  problem found.
  """
  @spec validate(map()) :: :ok | {:error, {:invalid_roll, String.t()}}
  def validate(concept_metadata) do
    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, &check_roll/1)
  end

  defp check_roll({{@roll_type, id}, %{@crit_range_key => range} = meta}) do
    case crit_range_problem(range, meta) do
      nil -> nil
      message -> {:error, {:invalid_roll, "roll #{inspect(id)} #{@crit_range_key} #{message}"}}
    end
  end

  defp check_roll(_entry), do: nil

  # A critical is read off one die's natural face, so the roll must be one
  # fixed die: with `dice_field` the dice aren't known until the roll.
  defp crit_range_problem(range, %{"dice" => notation}) do
    case Dice.parse(notation) do
      {:ok, %Dice{terms: [{1, sides}], multiplier: 1}} ->
        unless is_integer(range) and range in 1..sides,
          do: "must be a whole number from 1 to #{sides}, got: #{inspect(range)}"

      _ ->
        "needs the roll's \"dice\" to be one die, such as \"1d20\", got: #{inspect(notation)}"
    end
  end

  defp crit_range_problem(_range, _meta),
    do: "needs fixed \"dice\" of one die, such as \"1d20\""

  @doc """
  The crit range of a roll's metadata: the lowest natural face of its one
  die that is a critical, or `nil` for a roll without criticals.
  """
  @spec crit_range(map()) :: pos_integer() | nil
  def crit_range(roll_meta), do: Map.get(roll_meta, @crit_range_key)
end
