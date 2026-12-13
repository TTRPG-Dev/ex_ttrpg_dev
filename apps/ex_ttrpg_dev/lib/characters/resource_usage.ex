defmodule ExTTRPGDev.Characters.ResourceUsage do
  @moduledoc false
  # Changes to a character's stored resource usage, worked out against a
  # resolved state (for each resource's max), and the formulas that gate
  # them: the steps ExTTRPGDev.Characters.Resources builds spending,
  # restoring, recovering and performing from.

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.RuleSystem.{Dice, Expression, ResourceRules, Vocabulary}

  @resource_type Vocabulary.resource_type()

  # An amount is an integer, or a formula resolving to an integer or to
  # dice, which are rolled. `rolled` is the dice's sum before any modifier,
  # or nil when nothing was rolled. A result below zero (a low roll with a
  # negative modifier) is clamped to 0, so a recovery never costs anything.
  def roll_amount(n, _resolved) when is_integer(n), do: {:ok, %{rolled: nil, amount: max(n, 0)}}

  def roll_amount(formula, resolved) when is_binary(formula) do
    case Expression.evaluate(formula, resolved) do
      {:ok, n} when is_integer(n) ->
        {:ok, %{rolled: nil, amount: max(n, 0)}}

      {:ok, %Dice{} = dice} ->
        %{rolls: rolls, total: total} = Dice.roll(dice)
        {:ok, %{rolled: Enum.sum(rolls), amount: max(total, 0)}}

      {:ok, other} ->
        {:error, {:not_an_amount, other}}

      {:error, _} = error ->
        error
    end
  end

  # Spending takes from the temporary pool first and the resource after.
  # Stored usage above the max (the max dropped since) counts as the max,
  # so the character can't spend into a debt. Spending more than is
  # available is an error, or with `:clamp` spends all of it and returns
  # what was left over; the overflow is 0 whenever it was affordable.
  def spend(character, resolved, {id, meta}, {amount, mode}) do
    with {:ok, max} <- resolved_max(resolved, id) do
      %{used: used} = usage = usage_of(character, id)
      temporary = if ResourceRules.temporary?(meta), do: usage.temporary, else: 0
      used = min(used, max)
      available = max - used + temporary

      if amount > available and mode != :clamp do
        {:error, {:insufficient_resource, id, available}}
      else
        spent = min(amount, available)
        absorbed = min(temporary, spent)

        {:ok,
         put_usage(character, id, %{
           usage
           | used: used + spent - absorbed,
             temporary: temporary - absorbed
         }), amount - spent}
      end
    end
  end

  def restore(character, resolved, id, amount) do
    with {:ok, max} <- resolved_max(resolved, id) do
      usage = usage_of(character, id)
      {:ok, put_usage(character, id, %{usage | used: max(0, min(usage.used, max) - amount)})}
    end
  end

  # Usage is counted in whole units, so a max a formula resolves to a
  # fraction (an unfloored `/`) or dice can't be spent against.
  defp resolved_max(resolved, id) do
    case resolved[{@resource_type, id, Vocabulary.resource_fields().max}] do
      max when is_integer(max) and max >= 0 -> {:ok, max}
      other -> {:error, {:invalid_resource_max, id, other}}
    end
  end

  def usage_of(%Character{resource_usage: usage}, id),
    do: Map.get(usage, id, %{used: 0, temporary: 0})

  # An unused resource has no entry, so a fully recovered character
  # serializes the same as one that never spent anything. An entry loaded
  # with keys this version doesn't know is kept for them (see
  # ExTTRPGDev.Characters.UnknownFields).
  def put_usage(
        %Character{resource_usage: usage} = character,
        id,
        %{used: 0, temporary: 0} = entry
      )
      when not is_map_key(entry, :unknown_fields),
      do: %{character | resource_usage: Map.delete(usage, id)}

  def put_usage(%Character{resource_usage: usage} = character, id, entry),
    do: %{character | resource_usage: Map.put(usage, id, entry)}

  @doc false
  # Whether a change from `before` to `changed` took the resource's
  # current value to 0 (`:depleted`) or up from it (`:replenished`),
  # against the max in `resolved`; nil when it crossed neither way, or the
  # max isn't a whole number (it reads current 0 before and after).
  def crossing(before, changed, resolved, id) do
    case resolved_max(resolved, id) do
      {:ok, max} -> direction(current(before, id, max), current(changed, id, max))
      {:error, _} -> nil
    end
  end

  defp direction(was, 0) when was > 0, do: :depleted
  defp direction(0, now) when now > 0, do: :replenished
  defp direction(_was, _now), do: nil

  defp current(character, id, max), do: max - min(usage_of(character, id).used, max)

  @doc false
  # Empties a resource: its usage becomes its max. The temporary pool is
  # left alone (temporary_expires_on clears that).
  def deplete(character, resolved, id) do
    with {:ok, max} <- resolved_max(resolved, id) do
      usage = usage_of(character, id)
      {:ok, put_usage(character, id, %{usage | used: max})}
    end
  end

  @doc false
  # Recovers a resource fully.
  def reset(character, id) do
    usage = usage_of(character, id)
    put_usage(character, id, %{usage | used: 0})
  end

  @doc false
  # Evaluates a gating formula (an event's `requires`) against a resolved
  # state. As with effect `when` conditions, a number is met when it isn't
  # zero. `variables` are bare values the formula may read (see
  # Expression.evaluate/3).
  def condition(formula, resolved, variables \\ %{}) do
    with {:ok, value} <- Expression.evaluate(formula, resolved, variables) do
      condition_met(value)
    end
  end

  defp condition_met(value) when is_boolean(value), do: {:ok, value}
  defp condition_met(value) when is_number(value), do: {:ok, value != 0}
  defp condition_met(value), do: {:error, {:not_a_condition, value}}
end
