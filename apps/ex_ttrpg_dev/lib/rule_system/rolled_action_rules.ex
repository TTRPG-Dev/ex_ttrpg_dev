defmodule ExTTRPGDev.RuleSystem.RolledActionRules do
  @moduledoc """
  Reads and validates rolled outcome actions: resource actions that roll
  dice and apply the first outcome whose `when` holds (see "Rolled outcome
  actions" in `ExTTRPGDev.RuleSystem.Loader`).

  The checks run as part of `ExTTRPGDev.RuleSystem.ResourceRules.validate/3`,
  so a mistake fails the load. The readers assume validated metadata.
  """

  alias ExTTRPGDev.RuleSystem.{Dice, ResourceRules, Vocabulary}

  @outcome_keys ~w(when spend restore)

  @typedoc "A parsed outcome."
  @type outcome :: %{
          when: String.t(),
          spend: {resource_id :: String.t(), pos_integer()} | nil,
          restore: {resource_id :: String.t(), String.t() | non_neg_integer()} | nil
        }

  @doc "An action's `outcomes`, parsed, in declaration order."
  @spec outcomes([map()]) :: [outcome()]
  def outcomes(outcomes) do
    Enum.map(outcomes, fn outcome ->
      %{
        when: outcome["when"],
        spend: ResourceRules.parse_restores(outcome["spend"]),
        restore: ResourceRules.parse_restores(outcome["restore"])
      }
    end)
  end

  @doc false
  # Checks a rolled action's `roll` and `outcomes`. `known` is what
  # ResourceRules.validate/3 builds. Returns nil or an error.
  def check(path, meta, known) do
    check_roll(path <> ".roll", Map.get(meta, "roll"), known) ||
      check_outcomes(path <> ".outcomes", Map.get(meta, "outcomes"), known)
  end

  # Dice notation, or a formula producing dice (whose result type isn't
  # known until it's evaluated, so a formula giving a number fails at the
  # table).
  defp check_roll(path, roll, known) when is_binary(roll) do
    case Dice.parse(roll) do
      {:ok, _dice} -> nil
      {:error, _} -> ResourceRules.check_formula(path, roll, known, :invalid_resource_action)
    end
  end

  defp check_roll(path, nil, _known), do: action_error("#{path} is required with outcomes")

  defp check_roll(path, other, _known),
    do: action_error("#{path} must be dice notation or a formula, got: #{inspect(other)}")

  defp check_outcomes(path, [_ | _] = outcomes, known) do
    outcomes
    |> Enum.with_index(1)
    |> Enum.find_value(fn {outcome, n} -> check_outcome("#{path}[#{n}]", outcome, known) end)
  end

  defp check_outcomes(path, nil, _known), do: action_error("#{path} is required with roll")

  defp check_outcomes(path, other, _known),
    do: action_error("#{path} must be a non-empty list of tables, got: #{inspect(other)}")

  defp check_outcome(path, outcome, known) when is_map(outcome) do
    extra = outcome |> Map.keys() |> Enum.reject(&(&1 in @outcome_keys)) |> Enum.sort()

    if extra == [] do
      Enum.find_value(
        [
          {"when", &check_when/3},
          {"spend", &check_spend/3},
          {"restore", &ResourceRules.check_restores/3}
        ],
        fn {key, check} -> check.("#{path}.#{key}", outcome[key], known) end
      )
    else
      action_error("#{path} has unknown keys: #{Enum.join(extra, ", ")}")
    end
  end

  defp check_outcome(path, other, _known),
    do: action_error("#{path} must be a table, got: #{inspect(other)}")

  defp check_when(path, formula, known) when is_binary(formula) do
    known = Map.put(known, :variables, [Vocabulary.roll_variable()])
    ResourceRules.check_formula(path, formula, known, :invalid_resource_action)
  end

  defp check_when(path, nil, _known),
    do: action_error(~s|#{path} is required (use "true" for an outcome that always applies)|)

  defp check_when(path, other, _known),
    do: action_error("#{path} must be a formula string, got: #{inspect(other)}")

  defp check_spend(_path, nil, _known), do: nil
  defp check_spend(path, spend, known), do: ResourceRules.check_spends(path, spend, known)

  defp action_error(message), do: {:error, {:invalid_resource_action, message}}
end
