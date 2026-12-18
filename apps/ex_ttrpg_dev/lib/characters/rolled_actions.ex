defmodule ExTTRPGDev.Characters.RolledActions do
  @moduledoc false
  # Performs rolled outcome actions (a death saving throw): rolls the
  # action's dice, or makes one of the system's rolls, and applies the
  # first outcome whose `when` holds for the roll. See
  # ExTTRPGDev.Characters.perform/4 and "Rolled outcome actions" in
  # ExTTRPGDev.RuleSystem.RolledActionRules.

  alias ExTTRPGDev.Characters.{ResourceHooks, ResourceUsage, Rolls}
  alias ExTTRPGDev.RuleSystem.{Dice, Expression, Vocabulary}

  @resource_type Vocabulary.resource_type()

  @doc false
  # `resolved` is the character's state before the action: the roll,
  # every outcome's `when` and a restored amount are worked out from it.
  def perform(system, character, {action_id, action}, resolved) do
    with {:ok, rolled} <- roll(system, character, {action_id, action.roll}, resolved),
         {:ok, match} <- first_outcome(action_id, action.outcomes, resolved, rolled),
         {:ok, character} <- apply_outcome(system, character, resolved, {action_id, match}) do
      {:ok, character, Map.put(rolled, :outcome, match && elem(match, 1))}
    end
  end

  # `roll` is the natural roll (the dice summed, before any modifier) and
  # `total` adds the modifiers. A made roll's natural roll is its kept
  # dice, after rerolls and minimums, and its result is kept whole.
  defp roll(system, character, {_action_id, {roll_id, concept_id}}, resolved) do
    result = Rolls.make(system, {character, resolved}, {roll_id, concept_id})
    {:ok, %{roll: Enum.sum(result.rolls), total: result.total, roll_result: result}}
  end

  defp roll(_system, _character, {action_id, roll}, resolved) do
    with {:ok, dice} <- dice(action_id, roll, resolved) do
      %{rolls: rolls, total: total} = Dice.roll(dice)
      {:ok, %{roll: Enum.sum(rolls), total: total, roll_result: nil}}
    end
  end

  defp dice(action_id, roll, resolved) do
    with {:error, _} <- Dice.parse(roll) do
      case Expression.evaluate(roll, resolved) do
        {:ok, %Dice{} = dice} -> {:ok, dice}
        {:ok, other} -> {:error, {:invalid_roll, action_id, {:not_dice, other}}}
        {:error, reason} -> {:error, {:invalid_roll, action_id, reason}}
      end
    end
  end

  defp first_outcome(action_id, outcomes, resolved, rolled) do
    variables = %{
      Vocabulary.roll_variable() => rolled.roll,
      Vocabulary.total_variable() => rolled.total
    }

    outcomes
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, nil}, fn {outcome, n}, acc ->
      case ResourceUsage.condition(outcome.when, resolved, variables) do
        {:ok, true} -> {:halt, {:ok, {outcome, n}}}
        {:ok, false} -> {:cont, acc}
        {:error, reason} -> {:halt, {:error, {:invalid_outcome_condition, action_id, n, reason}}}
      end
    end)
  end

  # An outcome spends, then restores; each runs the hooks it triggers. No
  # outcome matching changes nothing.
  defp apply_outcome(_system, character, _resolved, {_action_id, nil}), do: {:ok, character}

  defp apply_outcome(system, character, resolved, {action_id, {outcome, _n}}) do
    with {:ok, character} <- spend(system, character, resolved, outcome.spend) do
      restore(system, character, resolved, {action_id, outcome.restore})
    end
  end

  defp spend(_system, character, _resolved, nil), do: {:ok, character}

  # An outcome's spend stops at 0, like a hook's: a natural 1 counts two
  # failures even with one left to go.
  defp spend(system, character, resolved, {id, amount}) do
    meta = system.concept_metadata[{@resource_type, id}]

    with {:ok, spent, overflow} <-
           ResourceUsage.spend(character, resolved, {id, meta}, {amount, :clamp}) do
      ResourceHooks.after_change(system, character, spent, {id, resolved, overflow})
    end
  end

  defp restore(_system, character, _resolved, {_action_id, nil}), do: {:ok, character}

  defp restore(system, character, resolved, {action_id, {id, amount}}) do
    with {:ok, %{amount: n}} <- restore_amount(action_id, amount, resolved),
         {:ok, restored} <-
           ResourceUsage.restore(
             character,
             resolved,
             {id, system.concept_metadata[{@resource_type, id}]},
             n
           ) do
      ResourceHooks.after_change(system, character, restored, {id, resolved, 0})
    end
  end

  defp restore_amount(action_id, amount, resolved) do
    case ResourceUsage.roll_amount(amount, resolved) do
      {:ok, _} = ok -> ok
      {:error, reason} -> {:error, {:invalid_restore_amount, action_id, reason}}
    end
  end
end
