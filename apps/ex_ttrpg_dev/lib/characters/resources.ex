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

  alias ExTTRPGDev.Characters.AppliedConcepts
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.RuleSystem.{Dice, Effect, Expression, ResourceRules, TimeRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @resource_type Vocabulary.resource_type()
  @event_type Vocabulary.event_type()
  @action_type Vocabulary.resource_action_type()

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
  def spend(%LoadedSystem{} = system, %Character{} = character, {resource_id, amount}, opts) do
    with {:ok, mode} <- overflow_mode(opts),
         :ok <- check_amount(amount),
         {:ok, meta} <- fetch_resource(system, resource_id) do
      {_effects, resolved} = Effects.resolved_state(system, character)

      case {mode, spend_resolved(character, resolved, {resource_id, meta}, {amount, mode})} do
        {:clamp, {:ok, character, overflow}} -> {:ok, character, %{overflow: overflow}}
        {:strict, {:ok, character, 0}} -> {:ok, character}
        {_mode, {:error, _} = error} -> error
      end
    end
  end

  defp overflow_mode(opts) do
    case Keyword.fetch(opts, :overflow) do
      :error -> {:ok, :strict}
      {:ok, :clamp} -> {:ok, :clamp}
      {:ok, other} -> {:error, {:invalid_option, :overflow, other}}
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

  @doc """
  Applies an event's automatic recoveries, and counts it against applied
  concepts' durations.

  See `ExTTRPGDev.Characters.trigger_event/3` for documentation.
  """
  def trigger_event(%LoadedSystem{} = system, %Character{} = character, event_id) do
    with {:ok, event_meta} <- fetch_event(system, event_id) do
      {_effects, resolved} = Effects.resolved_state(system, character)

      with :ok <- check_event_requirement(event_id, event_meta, resolved),
           {:ok, character} <- apply_recoveries(system, character, resolved, event_id) do
        character = expire_temporary_pools(system, character, event_id)
        character = AppliedConcepts.count_event(system, character, event_id)
        {:ok, pass_event_time(system, character, event_meta)}
      end
    end
  end

  # An event that `takes` time passes it after everything else the event
  # does, so a long rest's 8 hours end 8-hour effects too.
  defp pass_event_time(system, character, event_meta) do
    case ResourceRules.event_takes(event_meta, TimeRules.units(system.concept_metadata)) do
      nil -> character
      base -> AppliedConcepts.pass_base_time(system, character, base)
    end
  end

  defp fetch_event(system, event_id) do
    case Map.fetch(system.concept_metadata, {@event_type, event_id}) do
      {:ok, meta} -> {:ok, meta}
      :error -> {:error, {:unknown_event, event_id}}
    end
  end

  defp check_event_requirement(event_id, meta, resolved) do
    case ResourceRules.event_requirement(meta) do
      nil -> :ok
      requires -> evaluate_event_requirement(event_id, requires, resolved)
    end
  end

  defp evaluate_event_requirement(event_id, requires, resolved) do
    with {:ok, value} <- Expression.evaluate(requires, resolved),
         {:ok, met?} <- condition_met(value) do
      if met?, do: :ok, else: {:error, {:event_requirement_failed, event_id}}
    else
      {:error, reason} -> {:error, {:invalid_event_requirement, event_id, reason}}
    end
  end

  # As with effect `when` conditions, a number is met when it isn't zero.
  defp condition_met(value) when is_boolean(value), do: {:ok, value}
  defp condition_met(value) when is_number(value), do: {:ok, value != 0}
  defp condition_met(value), do: {:error, {:not_a_condition, value}}

  # Every amount is computed from the character as it was before the
  # event, so the order resources recover in can't change the result.
  defp apply_recoveries(system, character, resolved, event_id) do
    system
    |> recoveries_on(event_id)
    |> Enum.reduce_while({:ok, character}, fn {resource_id, amount}, {:ok, character} ->
      case recover(character, resolved, resource_id, amount) do
        {:ok, character} ->
          {:cont, {:ok, character}}

        {:error, reason} ->
          {:halt, {:error, {:invalid_recovery_amount, resource_id, event_id, reason}}}
      end
    end)
  end

  defp recoveries_on(system, event_id) do
    for {{@resource_type, resource_id}, meta} <- Enum.sort(system.concept_metadata),
        {^event_id, amount} <- ResourceRules.recoveries(meta),
        do: {resource_id, amount}
  end

  defp recover(character, _resolved, resource_id, :full) do
    usage = usage_of(character, resource_id)
    {:ok, put_usage(character, resource_id, %{usage | used: 0})}
  end

  defp recover(character, resolved, resource_id, amount) do
    with {:ok, %{amount: n}} <- roll_amount(amount, resolved) do
      restore_resolved(character, resolved, resource_id, n)
    end
  end

  defp expire_temporary_pools(system, character, event_id) do
    for {{@resource_type, resource_id}, meta} <- system.concept_metadata,
        event_id in ResourceRules.temporary_expires_on(meta),
        reduce: character do
      character ->
        usage = usage_of(character, resource_id)
        put_usage(character, resource_id, %{usage | temporary: 0})
    end
  end

  @doc """
  Performs a resource action: spends one resource to restore another,
  apply a concept, or both.

  See `ExTTRPGDev.Characters.perform/4` for documentation.
  """
  def perform(%LoadedSystem{} = system, %Character{} = character, action_id, opts \\ []) do
    with {:ok, action} <- fetch_action(system, action_id),
         :ok <- check_during(action_id, action.during, opts[:during]),
         {:ok, applied} <- applied_entry(system, action.applies) do
      {_effects, resolved} = Effects.resolved_state(system, character)
      {spend_id, spend_amount} = action.spends
      spend_meta = system.concept_metadata[{@resource_type, spend_id}]

      # The spend is checked before anything is rolled, and the restored
      # amount is computed from the state before the spend. The concept is
      # applied last, once nothing else can fail, so the action spends and
      # applies together or not at all.
      with {:ok, character, 0} <-
             spend_resolved(character, resolved, {spend_id, spend_meta}, {spend_amount, :strict}),
           {:ok, character, result} <-
             restore_action(character, resolved, action_id, action.restores) do
        {:ok, apply_application(system, character, applied), result}
      end
    end
  end

  defp restore_action(character, _resolved, _action_id, nil),
    do: {:ok, character, %{rolled: nil, restored: nil}}

  defp restore_action(character, resolved, action_id, {restore_id, restore_amount}) do
    with {:ok, %{rolled: rolled, amount: restored}} <-
           roll_action_amount(action_id, restore_amount, resolved),
         {:ok, character} <- restore_resolved(character, resolved, restore_id, restored) do
      {:ok, character, %{rolled: rolled, restored: restored}}
    end
  end

  # The load checks `applies` against the system, so this fails only for a
  # system changed under the caller; it's checked before anything changes.
  defp applied_entry(_system, nil), do: {:ok, nil}

  defp applied_entry(system, {key, opts}), do: AppliedConcepts.application(system, key, opts)

  defp apply_application(_system, character, nil), do: character

  defp apply_application(system, character, application),
    do: AppliedConcepts.put_application(system, character, application)

  defp fetch_action(system, action_id) do
    case Map.fetch(system.concept_metadata, {@action_type, action_id}) do
      {:ok, meta} -> {:ok, ResourceRules.action(meta)}
      :error -> {:error, {:unknown_resource_action, action_id}}
    end
  end

  defp check_during(_action_id, nil, _context), do: :ok

  defp check_during(action_id, during, context) do
    if context in during,
      do: :ok,
      else: {:error, {:not_available_during, action_id, during, context}}
  end

  defp roll_action_amount(action_id, amount, resolved) do
    case roll_amount(amount, resolved) do
      {:ok, _} = ok -> ok
      {:error, reason} -> {:error, {:invalid_restore_amount, action_id, reason}}
    end
  end

  # An amount is an integer, or a formula resolving to an integer or to
  # dice, which are rolled. `rolled` is the dice's sum before any modifier,
  # or nil when nothing was rolled. A result below zero (a low roll with a
  # negative modifier) is clamped to 0, so a recovery never costs anything.
  defp roll_amount(n, _resolved) when is_integer(n), do: {:ok, %{rolled: nil, amount: max(n, 0)}}

  defp roll_amount(formula, resolved) when is_binary(formula) do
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
  defp spend_resolved(character, resolved, {id, meta}, {amount, mode}) do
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
  # serializes the same as one that never spent anything. An entry loaded
  # with keys this version doesn't know is kept for them (see
  # ExTTRPGDev.Characters.UnknownFields).
  defp put_usage(
         %Character{resource_usage: usage} = character,
         id,
         %{used: 0, temporary: 0} = entry
       )
       when not is_map_key(entry, :unknown_fields),
       do: %{character | resource_usage: Map.delete(usage, id)}

  defp put_usage(%Character{resource_usage: usage} = character, id, entry),
    do: %{character | resource_usage: Map.put(usage, id, entry)}
end
