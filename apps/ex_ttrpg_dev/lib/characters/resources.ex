defmodule ExTTRPGDev.Characters.Resources do
  @moduledoc """
  Table-time character state: the resources a character spends and
  recovers (hit points, Hit Dice, spell slots, limited-use features).

  A character stores only how much of each resource it has used (and any
  temporary pool, see `ExTTRPGDev.Characters.Character`). That usage
  contributes to each resource's `used` node, and the resource's `current`
  node is derived from it and the resource's `max` (see "Resources, events
  and resource actions" in `ExTTRPGDev.RuleSystem.ResourceRules`).

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.resources/2`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.AppliedConcepts
  alias ExTTRPGDev.Characters.Change
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.ResourceHooks
  alias ExTTRPGDev.Characters.RolledActions
  alias ExTTRPGDev.Characters.ResourceUsage
  alias ExTTRPGDev.RuleSystem.{Effect, ResourceRules, TimeRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @resource_type Vocabulary.resource_type()
  @event_type Vocabulary.event_type()
  @action_type Vocabulary.resource_action_type()

  @doc """
  The effects through which a character's stored usage reaches its
  resources' `used` and `temporary` nodes.

  `maxes` holds resources' current maxes, by ID. Usage recorded with the
  max it was counted against (a resource with `keeps = "current"`) is
  counted again against the resource's max here when it differs, so what
  was left stays put; without a max here it's taken as stored. See
  `ExTTRPGDev.Characters.Effects.resolved_state/2`.

  Usage of a resource the system doesn't declare (e.g. one removed from
  the system since) is left out.
  """
  @spec usage_effects(map(), Character.t(), %{String.t() => non_neg_integer()}) :: [Effect.t()]
  def usage_effects(system, %Character{resource_usage: usage}, maxes \\ %{}) do
    fields = Vocabulary.resource_fields()

    usage
    |> Enum.sort()
    |> Enum.flat_map(fn {id, %{temporary: temporary} = entry} ->
      used =
        case Map.fetch(maxes, id) do
          {:ok, max} -> ResourceUsage.used_against(entry, max)
          :error -> entry.used
        end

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
  The maxes, by resource ID, that a character's usage has to be counted
  against again: those of resources whose usage was recorded against a
  different max (see `usage_effects/3`). Empty when none moved, which is
  the usual case. A max that isn't a whole number is left out.
  """
  @spec moved_maxes(Character.t(), map()) :: %{String.t() => non_neg_integer()}
  def moved_maxes(%Character{resource_usage: usage}, resolved) do
    max_field = Vocabulary.resource_fields().max

    for {id, %{counted_max: counted}} <- usage,
        max = resolved[{@resource_type, id, max_field}],
        is_integer(max) and max >= 0 and max != counted,
        into: %{},
        do: {id, max}
  end

  @doc """
  Returns every resource the system declares, with its current and max
  value for the character.

  See `ExTTRPGDev.Characters.resources/2` for documentation.
  """
  def resources(%LoadedSystem{} = system, %Character{} = character) do
    with {:ok, resolved} <- Effects.resolved_nodes(system, character),
         do: {:ok, resolved_resources(system, resolved)}
  end

  defp resolved_resources(system, resolved) do
    fields = Vocabulary.resource_fields()

    for {{@resource_type, id}, meta} <- system.concept_metadata, into: %{} do
      value = &resolved[{@resource_type, id, &1}]
      state = %{current: value.(fields.current), max: value.(fields.max)}

      state =
        if ResourceRules.temporary?(meta),
          do: Map.put(state, :temporary, value.(fields.temporary)),
          else: state

      state =
        if ResourceRules.can_be_unlimited?(meta),
          do: Map.put(state, :unlimited, ResourceRules.unlimited?(resolved, id)),
          else: state

      {id, state}
    end
  end

  @doc """
  Returns every resource action the system declares, with whether the
  character can perform it now and the events it's limited to.

  See `ExTTRPGDev.Characters.resource_actions/2` for documentation.
  """
  def resource_actions(%LoadedSystem{} = system, %Character{} = character) do
    with {:ok, resolved} <- Effects.resolved_nodes(system, character) do
      {:ok,
       for {{@action_type, id}, meta} <- system.concept_metadata, into: %{} do
         {id, action_state({id, ResourceRules.action(meta)}, {system, character, resolved})}
       end}
    end
  end

  # An `available_when` that doesn't evaluate makes only its own action
  # unavailable, with the reason perform/4 would give, so one broken
  # action doesn't hide the rest.
  defp action_state({id, action}, {_system, _character, resolved} = context) do
    state = %{available: false, during: action.during, error: nil}

    case check_available(id, action.available_when, resolved) do
      :ok -> %{state | available: exchange_possible?(action, context)}
      {:error, {:action_unavailable, _}} -> state
      {:error, reason} -> %{state | error: reason}
    end
  end

  # Whether perform/4 could make the action. For an exchange: its spend
  # is affordable and both resources have a max it can count against.
  # Asked of the same functions perform/4 uses, so the listing and the
  # action can't disagree (a max that isn't a whole number reads current
  # 0 but refuses every spend and restore). Nothing is rolled: the
  # restored amount isn't needed to know whether restoring is possible.
  # Adding to a temporary pool doesn't count against the max, so only
  # the spend matters then.
  defp exchange_possible?(%{kind: :exchange} = action, {system, character, resolved}) do
    {spend_id, amount} = action.spends
    spend = resource_with_meta(system, spend_id)
    restores = if action.restores_temporary, do: nil, else: action.restores

    with {:ok, _spent, 0} <- ResourceUsage.spend(character, resolved, spend, {amount, :strict}),
         {:ok, _restored} <- restore_possible(system, character, resolved, restores) do
      true
    else
      _ -> false
    end
  end

  # A rolled outcome action spends nothing up front, and an outcome's
  # spend stops at 0, so only the maxes matter: every resource any outcome
  # could spend or restore needs one perform/4 can count against. Which
  # outcome matches isn't known until the roll, so one broken resource
  # makes the action unavailable even if its outcome is unlikely.
  defp exchange_possible?(%{kind: :rolled, outcomes: outcomes}, {system, character, resolved}) do
    outcomes
    |> Enum.flat_map(&[&1.spend, &1.restore])
    |> Enum.reject(&is_nil/1)
    |> Enum.all?(&match?({:ok, _}, restore_possible(system, character, resolved, &1)))
  end

  defp restore_possible(_system, character, _resolved, nil), do: {:ok, character}

  defp restore_possible(system, character, resolved, {restore_id, _amount}),
    do: ResourceUsage.restore(character, resolved, resource_with_meta(system, restore_id), 0)

  @doc """
  Spends `amount` of a resource, temporary pool first.

  See `ExTTRPGDev.Characters.spend/5` for documentation.
  """
  def spend(%LoadedSystem{} = system, %Character{} = character, {resource_id, amount}, opts) do
    with {:ok, mode} <- overflow_mode(opts),
         :ok <- check_amount(amount),
         {:ok, meta} <- fetch_resource(system, resource_id) do
      with {:ok, resolved} <- Effects.resolved_nodes(system, character),
           {:ok, spent, overflow} <-
             ResourceUsage.spend(character, resolved, {resource_id, meta}, {amount, mode}),
           {:ok, spent} <-
             ResourceHooks.after_change(
               system,
               character,
               spent,
               {resource_id, resolved, overflow}
             ) do
        spend_result(mode, spent, overflow)
      end
    end
  end

  defp spend_result(:clamp, character, overflow), do: {:ok, character, %{overflow: overflow}}
  defp spend_result(:strict, character, _overflow), do: {:ok, character}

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
         {:ok, meta} <- fetch_resource(system, resource_id) do
      with {:ok, resolved} <- Effects.resolved_nodes(system, character),
           {:ok, restored} <-
             ResourceUsage.restore(character, resolved, {resource_id, meta}, amount) do
        ResourceHooks.after_change(system, character, restored, {resource_id, resolved, 0})
      end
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
      usage = ResourceUsage.usage_of(character, resource_id)
      {:ok, ResourceUsage.put_usage(character, resource_id, %{usage | temporary: amount})}
    end
  end

  @doc """
  Applies an event's automatic depletions and recoveries, and counts it
  against applied concepts' durations.

  See `ExTTRPGDev.Characters.trigger_event/3` for documentation.
  """
  def trigger_event(%LoadedSystem{} = system, %Character{} = character, event_id) do
    with {:ok, event_meta} <- fetch_event(system, event_id) do
      with {:ok, resolved} <- Effects.resolved_nodes(system, character),
           :ok <- check_event_requirement(event_id, event_meta, resolved),
           {:ok, character} <- apply_usage_changes(system, character, resolved, event_id) do
        character = expire_temporary_pools(system, character, event_id)

        changed =
          system
          |> AppliedConcepts.count_event(character, event_id)
          |> then(&pass_event_time(system, &1, event_meta))

        {:ok,
         %Change{
           before: character,
           after: changed,
           full: full_recoveries(system, event_id)
         }}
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
    case ResourceUsage.condition(requires, resolved) do
      {:ok, true} -> :ok
      {:ok, false} -> {:error, {:event_requirement_failed, event_id}}
      {:error, reason} -> {:error, {:invalid_event_requirement, event_id, reason}}
    end
  end

  # Emptying runs before recovering, so a resource that both depletes and
  # recovers on one event ends with exactly that event's recovery: what
  # was left from before doesn't carry over. Every max and amount is read
  # from the character as it was before the event, so neither the order
  # resources change in nor a hook can change the result. Hooks run after
  # every change, for the net change across the event.
  defp apply_usage_changes(system, character, resolved, event_id) do
    changes =
      Enum.map(depletions_on(system, event_id), &{:deplete, &1}) ++
        Enum.map(recoveries_on(system, event_id), &{:recover, &1})

    with {:ok, changed} <- reduce_changes(system, changes, character, {resolved, event_id}) do
      ids = changes |> Enum.map(fn {_kind, change} -> resource_id(change) end) |> Enum.uniq()
      ResourceHooks.after_changes(system, character, changed, {ids, resolved})
    end
  end

  defp reduce_changes(system, changes, character, {resolved, event_id}) do
    Enum.reduce_while(changes, {:ok, character}, fn change, {:ok, character} ->
      case change_usage(system, change, character, {resolved, event_id}) do
        {:ok, character} -> {:cont, {:ok, character}}
        error -> {:halt, error}
      end
    end)
  end

  defp change_usage(system, {:deplete, resource_id}, character, {resolved, _event_id}),
    do: ResourceUsage.deplete(character, resolved, resource_with_meta(system, resource_id))

  defp change_usage(system, {:recover, {resource_id, amount}}, character, {resolved, event_id}),
    do: recover(character, resolved, {resource_with_meta(system, resource_id), amount}, event_id)

  defp resource_with_meta(system, resource_id),
    do: {resource_id, system.concept_metadata[{@resource_type, resource_id}]}

  defp resource_id({resource_id, _amount}), do: resource_id
  defp resource_id(resource_id), do: resource_id

  defp depletions_on(system, event_id) do
    for {{@resource_type, resource_id}, meta} <- Enum.sort(system.concept_metadata),
        event_id in ResourceRules.depletes_on(meta),
        do: resource_id
  end

  # A full recovery leaves the resource full at the end of the event, so a
  # kept resource whose max the event also moves (a long rest ending
  # exhaustion) is refilled to its new max.
  defp full_recoveries(system, event_id),
    do: for({id, :full} <- recoveries_on(system, event_id), do: id)

  defp recoveries_on(system, event_id) do
    for {{@resource_type, resource_id}, meta} <- Enum.sort(system.concept_metadata),
        {^event_id, amount} <- ResourceRules.recoveries(meta),
        do: {resource_id, amount}
  end

  defp recover(character, resolved, {resource, :full}, _event_id),
    do: {:ok, ResourceUsage.reset(character, resolved, resource)}

  defp recover(character, resolved, {{resource_id, _meta} = resource, amount}, event_id) do
    with {:ok, %{amount: n}} <- ResourceUsage.roll_amount(amount, resolved),
         {:ok, _} = ok <- ResourceUsage.restore(character, resolved, resource, n) do
      ok
    else
      {:error, reason} -> {:error, {:invalid_recovery_amount, resource_id, event_id, reason}}
    end
  end

  defp expire_temporary_pools(system, character, event_id) do
    for {{@resource_type, resource_id}, meta} <- system.concept_metadata,
        event_id in ResourceRules.temporary_expires_on(meta),
        reduce: character do
      character ->
        usage = ResourceUsage.usage_of(character, resource_id)
        ResourceUsage.put_usage(character, resource_id, %{usage | temporary: 0})
    end
  end

  @doc """
  Performs a resource action: spends one resource to restore another,
  apply a concept, or both.

  See `ExTTRPGDev.Characters.perform/4` for documentation.
  """
  def perform(%LoadedSystem{} = system, %Character{} = character, action_id, opts \\ []) do
    with {:ok, action} <- fetch_action(system, action_id),
         :ok <- check_during(action_id, action.during, opts[:during]) do
      with {:ok, resolved} <- Effects.resolved_nodes(system, character),
           :ok <- check_available(action_id, action.available_when, resolved),
           do: perform_kind(system, character, {action_id, action}, resolved)
    end
  end

  defp perform_kind(system, character, {_id, %{kind: :exchange}} = action, resolved),
    do: exchange(system, character, action, resolved)

  defp perform_kind(system, character, {_id, %{kind: :rolled}} = action, resolved),
    do: RolledActions.perform(system, character, action, resolved)

  defp check_available(_action_id, nil, _resolved), do: :ok

  defp check_available(action_id, available_when, resolved) do
    case ResourceUsage.condition(available_when, resolved) do
      {:ok, true} -> :ok
      {:ok, false} -> {:error, {:action_unavailable, action_id}}
      {:error, reason} -> {:error, {:invalid_action_condition, action_id, reason}}
    end
  end

  # The spend is checked before anything is rolled, and the restored
  # amount is computed from the state before the spend. The concept is
  # applied last, once nothing else can fail, so the action spends and
  # applies together or not at all. Each change runs its hooks.
  defp exchange(system, character, {action_id, action}, resolved) do
    {spend_id, spend_amount} = action.spends
    spend_meta = system.concept_metadata[{@resource_type, spend_id}]

    with {:ok, applied} <- applied_entry(system, action.applies),
         {:ok, spent, 0} <-
           ResourceUsage.spend(
             character,
             resolved,
             {spend_id, spend_meta},
             {spend_amount, :strict}
           ),
         {:ok, spent} <-
           ResourceHooks.after_change(system, character, spent, {spend_id, resolved, 0}),
         {:ok, character, result} <-
           restore_action(system, spent, resolved, {action_id, action}) do
      change = %Change{before: character, after: apply_application(system, character, applied)}
      {:ok, change, result}
    end
  end

  defp restore_action(_system, character, _resolved, {_action_id, %{restores: nil}}),
    do: {:ok, character, %{rolled: nil, restored: nil}}

  defp restore_action(system, character, resolved, {action_id, action}) do
    {restore_id, restore_amount} = action.restores

    with {:ok, %{rolled: rolled, amount: restored}} <-
           roll_action_amount(action_id, restore_amount, resolved),
         {:ok, changed} <-
           restore_into(
             character,
             resolved,
             {resource_with_meta(system, restore_id), action.restores_temporary},
             restored
           ),
         {:ok, changed} <-
           ResourceHooks.after_change(system, character, changed, {restore_id, resolved, 0}) do
      {:ok, changed, %{rolled: rolled, restored: restored}}
    end
  end

  defp restore_into(character, _resolved, {{id, _meta}, true}, amount),
    do: {:ok, ResourceUsage.add_temporary(character, id, amount)}

  defp restore_into(character, resolved, {resource, false}, amount),
    do: ResourceUsage.restore(character, resolved, resource, amount)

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
    case ResourceUsage.roll_amount(amount, resolved) do
      {:ok, _} = ok -> ok
      {:error, reason} -> {:error, {:invalid_restore_amount, action_id, reason}}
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
end
