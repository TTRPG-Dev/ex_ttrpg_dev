defmodule ExTTRPGDev.Characters.Resources do
  @moduledoc """
  Table-time character state: the resources a character spends and
  recovers (hit points, Hit Dice, spell slots, limited-use features).

  A character stores only how much of each resource it has used (and any
  temporary pool, see `ExTTRPGDev.Characters.Character`). That usage
  contributes to each resource's `used` node, and the resource's `current`
  node is derived from it and the resource's `max` (see "Resources, events
  and resource actions" in `ExTTRPGDev.RuleSystem.Loader`).

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.resources/2`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.RuleSystem.{Effect, ResourceRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @resource_type Vocabulary.resource_type()

  @doc """
  The effects through which a character's stored usage reaches its
  resources' `used` and `temporary` nodes.

  Usage of a resource the system doesn't declare (e.g. one removed from
  the system since) is left out.
  """
  @spec usage_effects(map(), Character.t()) :: [Effect.t()]
  def usage_effects(system, %Character{resource_usage: usage}) do
    fields = Vocabulary.resource_fields()

    usage
    |> Enum.sort()
    |> Enum.flat_map(fn {id, %{used: used, temporary: temporary}} ->
      [{fields.used, used}, {fields.temporary, temporary}]
      |> Enum.filter(fn {field, value} ->
        value != 0 and Map.has_key?(system.nodes, {@resource_type, id, field})
      end)
      |> Enum.map(fn {field, value} ->
        %Effect{source: nil, target: {@resource_type, id, field}, value: value}
      end)
    end)
  end

  @doc """
  Returns every resource the system declares, with its current and max
  value for the character.

  See `ExTTRPGDev.Characters.resources/2` for documentation.
  """
  def resources(%LoadedSystem{} = system, %Character{} = character) do
    {_effects, resolved} = Effects.resolved_state(system, character)
    fields = Vocabulary.resource_fields()

    for {{@resource_type, id}, meta} <- system.concept_metadata, into: %{} do
      value = &resolved[{@resource_type, id, &1}]
      state = %{current: value.(fields.current), max: value.(fields.max)}

      state =
        if ResourceRules.temporary?(meta),
          do: Map.put(state, :temporary, value.(fields.temporary)),
          else: state

      {id, state}
    end
  end

  @doc """
  Spends `amount` of a resource, temporary pool first.

  See `ExTTRPGDev.Characters.spend/4` for documentation.
  """
  def spend(%LoadedSystem{} = system, %Character{} = character, resource_id, amount) do
    with :ok <- check_amount(amount),
         {:ok, meta} <- fetch_resource(system, resource_id) do
      {_effects, resolved} = Effects.resolved_state(system, character)
      spend_resolved(character, resolved, {resource_id, meta}, amount)
    end
  end

  @doc """
  Restores `amount` of a resource, up to its max.

  See `ExTTRPGDev.Characters.restore/4` for documentation.
  """
  def restore(%LoadedSystem{} = system, %Character{} = character, resource_id, amount) do
    with :ok <- check_amount(amount),
         {:ok, _meta} <- fetch_resource(system, resource_id) do
      {_effects, resolved} = Effects.resolved_state(system, character)
      restore_resolved(character, resolved, resource_id, amount)
    end
  end

  @doc """
  Replaces a resource's temporary pool with `amount`.

  See `ExTTRPGDev.Characters.set_temporary/4` for documentation.
  """
  def set_temporary(%LoadedSystem{} = system, %Character{} = character, resource_id, amount) do
    with :ok <- check_amount(amount),
         {:ok, meta} <- fetch_resource(system, resource_id),
         :ok <- check_temporary_pool(resource_id, meta) do
      usage = usage_of(character, resource_id)
      {:ok, put_usage(character, resource_id, %{usage | temporary: amount})}
    end
  end

  # Spending takes from the temporary pool first and the resource after.
  # Stored usage above the max (the max dropped since) counts as the max,
  # so the character can't spend into a debt.
  defp spend_resolved(character, resolved, {id, meta}, amount) do
    with {:ok, max} <- resolved_max(resolved, id) do
      %{used: used} = usage = usage_of(character, id)
      temporary = if ResourceRules.temporary?(meta), do: usage.temporary, else: 0
      used = min(used, max)
      available = max - used + temporary

      if amount > available do
        {:error, {:insufficient_resource, id, available}}
      else
        absorbed = min(temporary, amount)

        {:ok,
         put_usage(character, id, %{
           used: used + amount - absorbed,
           temporary: temporary - absorbed
         })}
      end
    end
  end

  defp restore_resolved(character, resolved, id, amount) do
    with {:ok, max} <- resolved_max(resolved, id) do
      usage = usage_of(character, id)
      {:ok, put_usage(character, id, %{usage | used: max(0, min(usage.used, max) - amount)})}
    end
  end

  defp check_amount(amount) when is_integer(amount) and amount >= 0, do: :ok
  defp check_amount(amount), do: {:error, {:invalid_amount, amount}}

  defp fetch_resource(system, resource_id) do
    case Map.fetch(system.concept_metadata, {@resource_type, resource_id}) do
      {:ok, meta} -> {:ok, meta}
      :error -> {:error, {:unknown_resource, resource_id}}
    end
  end

  defp check_temporary_pool(resource_id, meta) do
    if ResourceRules.temporary?(meta),
      do: :ok,
      else: {:error, {:no_temporary_pool, resource_id}}
  end

  # Usage is counted in whole units, so a max a formula resolves to a
  # fraction (an unfloored `/`) or dice can't be spent against.
  defp resolved_max(resolved, id) do
    case resolved[{@resource_type, id, Vocabulary.resource_fields().max}] do
      max when is_integer(max) and max >= 0 -> {:ok, max}
      other -> {:error, {:invalid_resource_max, id, other}}
    end
  end

  defp usage_of(%Character{resource_usage: usage}, id),
    do: Map.get(usage, id, %{used: 0, temporary: 0})

  # An unused resource has no entry, so a fully recovered character
  # serializes the same as one that never spent anything.
  defp put_usage(%Character{resource_usage: usage} = character, id, %{used: 0, temporary: 0}),
    do: %{character | resource_usage: Map.delete(usage, id)}

  defp put_usage(%Character{resource_usage: usage} = character, id, entry),
    do: %{character | resource_usage: Map.put(usage, id, entry)}
end
