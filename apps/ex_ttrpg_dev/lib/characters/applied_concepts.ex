defmodule ExTTRPGDev.Characters.AppliedConcepts do
  @moduledoc """
  Applying concepts to a character and removing them (conditions, states
  such as raging, exhaustion), and how the applied list reaches the
  character's active concepts and the `level` nodes the loader synthesizes
  (see "Applied concepts" in `ExTTRPGDev.RuleSystem.Loader`).

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.apply_concept/5`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.{
    AppliedConcept,
    Change,
    Character,
    Duration,
    Effects,
    KeptResources
  }

  alias ExTTRPGDev.RuleSystem.{AppliedRules, Effect, TimeRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  Applies a concept to a character.

  See `ExTTRPGDev.Characters.apply_concept/5` for documentation.
  """
  def apply_concept(%LoadedSystem{} = system, %Character{} = character, {type_id, id}, opts) do
    apply_with(system, character, {{type_id, id}, opts}, run_hooks: true)
  end

  @doc false
  # As apply_concept/4; `kept_opts` set the Change's fields (a hook
  # applying a concept passes `run_hooks: false`).
  def apply_with(system, character, {key, opts}, kept_opts) do
    with {:ok, application} <- application(system, key, opts) do
      KeptResources.after_change(
        system,
        struct!(
          %Change{before: character, after: put_application(system, character, application)},
          kept_opts
        )
      )
    end
  end

  @doc """
  Removes an applied concept from a character.

  See `ExTTRPGDev.Characters.remove_concept/4` for documentation.
  """
  def remove_concept(%LoadedSystem{} = system, %Character{} = character, key),
    do: remove_concept(system, character, key, run_hooks: true)

  @doc false
  # As remove_concept/3; `kept_opts` as for apply_with/4.
  def remove_concept(system, character, {type_id, _id} = key, kept_opts) do
    applied? = Enum.any?(character.applied_concepts, &(AppliedConcept.key(&1) == key))

    # An applied entry can always be removed, even one the system no
    # longer declares or can no longer apply.
    cond do
      applied? ->
        KeptResources.after_change(
          system,
          struct!(
            %Change{before: character, after: delete_entry(system, character, key)},
            kept_opts
          )
        )

      not AppliedRules.appliable?(system, type_id) ->
        {:error, {:not_appliable, type_id}}

      Map.has_key?(system.concept_metadata, key) ->
        {:ok, character}

      true ->
        {:error, {:unknown_concept, key}}
    end
  end

  @doc false
  # Checks that `{type_id, id}` can be applied with `opts` (`:level` or
  # `:add_levels`, and `:ends_on` / `:lasts`), returning what applying it
  # would do. Applying what this returns can't fail, so a caller that
  # applies alongside other changes (a resource action) checks first and
  # changes nothing on an error.
  def application(system, {type_id, _id} = key, opts) do
    with :ok <- check_appliable(system, type_id),
         {:ok, meta} <- fetch_concept(system, key),
         levels = AppliedRules.levels(meta),
         {:ok, change} <- level_change(key, levels, opts),
         {:ok, duration} <- duration(system, key, meta, opts) do
      {:ok,
       %{
         key: key,
         levels: levels,
         change: change,
         duration: duration,
         default: default_durations(system, meta),
         in_base_units: in_base_units(system)
       }}
    end
  end

  defp level_change(key, levels, opts) do
    case AppliedRules.level_change(levels, opts[:level], opts[:add_levels]) do
      {:ok, change} -> {:ok, change}
      {:error, {reason, value}} -> {:error, {reason, key, value, levels}}
      {:error, reason} -> {:error, {reason, key}}
    end
  end

  # A caller's `:ends_on` or `:lasts` replaces the concept's whole
  # duration: what it doesn't give, the duration doesn't have. Overriding
  # one and keeping the concept's other would leave a default limit in
  # place that the caller may not know about.
  defp duration(system, key, meta, opts) do
    if Keyword.has_key?(opts, :ends_on) or Keyword.has_key?(opts, :lasts) do
      with {:ok, ends_on} <- parse_ends_on(system, key, Keyword.get(opts, :ends_on, [])),
           {:ok, time_left} <- parse_lasts(system, key, Keyword.get(opts, :lasts)) do
        {:ok, Duration.new(ends_on, time_left)}
      end
    else
      {:ok, default_duration(system, meta)}
    end
  end

  defp parse_ends_on(system, key, ends_on) do
    case AppliedRules.parse_ends_on(ends_on, event_ids(system)) do
      {:ok, parsed} -> {:ok, parsed}
      {:error, reason} -> {:error, {:invalid_ends_on, key, reason}}
    end
  end

  defp parse_lasts(_system, _key, nil), do: {:ok, nil}

  defp parse_lasts(system, key, lasts) do
    case TimeRules.parse_amount(lasts, TimeRules.units(system.concept_metadata)) do
      {:ok, base} -> {:ok, {base, TimeRules.base_unit(system.concept_metadata)}}
      {:error, reason} -> {:error, {:invalid_lasts, key, reason}}
    end
  end

  defp event_ids(system) do
    event_type = Vocabulary.event_type()
    for {{^event_type, id}, _meta} <- system.concept_metadata, into: MapSet.new(), do: id
  end

  @doc false
  # The durations an entry with none recorded stands for: the one its
  # concept's own `ends_on` gives.
  def default_durations(system, meta), do: [default_duration(system, meta)]

  defp default_duration(system, meta) do
    units = TimeRules.units(system.concept_metadata)

    time_left =
      case AppliedRules.lasts(meta, units) do
        nil -> nil
        base -> {base, TimeRules.base_unit(system.concept_metadata)}
      end

    Duration.new(AppliedRules.ends_on(meta), time_left)
  end

  @doc false
  # Applies what application/3 returned. A set level replaces the current
  # one. Added levels count from 0 when the concept isn't applied, stop at
  # its `levels`, and remove it when they bring it to 0 or below.
  #
  # Every application but losing levels starts a duration of its own (see
  # add_duration/2), so the concept lasts until the longest-running one
  # ends.
  def put_application(system, %Character{} = character, %{key: key} = application) do
    current = Enum.find(character.applied_concepts, &(AppliedConcept.key(&1) == key))
    current_level = if current, do: current.level, else: 0

    case new_level(application, current_level) do
      level when level >= 1 ->
        durations = durations_after(current, application)
        put_entry(character, key, level, durations)

      _ when is_nil(current) ->
        character

      _ ->
        delete_entry(system, character, key)
    end
  end

  defp new_level(%{change: :applied}, current), do: max(current, 1)
  defp new_level(%{change: {:set, level}}, _current), do: level
  defp new_level(%{change: {:add, n}, levels: levels}, current), do: min(current + n, levels)

  defp durations_after(nil, %{duration: duration}), do: [duration]
  defp durations_after(current, %{change: {:add, n}}) when n < 0, do: current.durations

  defp durations_after(current, %{duration: duration, default: default} = application),
    do: add_duration(current.durations || default, duration, application.in_base_units)

  # A duration that never ends makes the others moot, so it replaces them.
  # One the same as a duration already running would end with it, so it
  # isn't added twice. Time left is compared in base units, as a saved
  # duration may count it in another unit than a fresh one.
  defp add_duration(durations, duration, in_base_units) do
    running? = fn -> Enum.any?(durations, &(in_base_units.(&1) == in_base_units.(duration))) end

    cond do
      Duration.indefinite?(duration) -> [duration]
      Enum.any?(durations, &Duration.indefinite?/1) -> durations
      running?.() -> durations
      true -> durations ++ [duration]
    end
  end

  # Converts a duration's time left to the system's base unit.
  defp in_base_units(system) do
    units = TimeRules.units(system.concept_metadata)
    base_unit = TimeRules.base_unit(system.concept_metadata)
    &Duration.in_base_units(&1, units, base_unit)
  end

  # Sets an applied concept's level and durations, keeping its place in
  # the list when it's already applied.
  defp put_entry(
         %Character{applied_concepts: applied} = character,
         {type, id} = key,
         level,
         durations
       ) do
    case Enum.find_index(applied, &(AppliedConcept.key(&1) == key)) do
      nil ->
        entry = %AppliedConcept{type: type, id: id, level: level, durations: durations}
        %{character | applied_concepts: applied ++ [entry]}

      index ->
        updated = List.update_at(applied, index, &%{&1 | level: level, durations: durations})
        %{character | applied_concepts: updated}
    end
  end

  @doc false
  # Counts one occurrence of an event against every applied concept: each
  # duration counting it down drops by one, and the concept is removed
  # when its last duration ends (see delete_entry/3). Then a concept that
  # is still applied loses the levels its `reduced_on` gives for the
  # event, and is removed at 0. An entry the system can't apply is left
  # as it is.
  def count_event(system, %Character{} = character, event_id) do
    for key <- active_keys(system, character), reduce: character do
      character ->
        character
        |> advance_durations(system, key, &Duration.count(&1, event_id))
        |> reduce_level(system, key, event_id)
    end
  end

  @doc """
  Passes time for a character's applied concepts.

  See `ExTTRPGDev.Characters.pass_time/4` for documentation.
  """
  def pass_time(%LoadedSystem{} = system, %Character{} = character, amount, unit) do
    units = TimeRules.units(system.concept_metadata)

    with :ok <- check_time_units(units),
         :ok <- check_time_amount(amount),
         {:ok, base} <- TimeRules.to_base(units, amount, unit) do
      KeptResources.after_change(system, %Change{
        before: character,
        after: pass_base_time(system, character, base)
      })
    end
  end

  defp check_time_units(units) when units == %{}, do: {:error, :no_time_units}
  defp check_time_units(_units), do: :ok

  defp check_time_amount(amount) when is_integer(amount) and amount >= 0, do: :ok
  defp check_time_amount(amount), do: {:error, {:invalid_amount, amount}}

  @doc false
  # Passes `base` base units of time against every applied concept's
  # durations, removing a concept when its last duration runs out. An
  # entry the system can't apply is left as it is.
  def pass_base_time(system, %Character{} = character, base) do
    units = TimeRules.units(system.concept_metadata)
    base_unit = TimeRules.base_unit(system.concept_metadata)

    for key <- active_keys(system, character), reduce: character do
      character ->
        advance_durations(character, system, key, &Duration.pass(&1, base, units, base_unit))
    end
  end

  # Runs `step` on each of an applied concept's durations: it returns
  # `{:running, duration}` or `:ended`. The concept is removed when none
  # is left running. An entry the step doesn't change is left as it is,
  # so unrecorded durations stay unrecorded. An entry already gone has
  # nothing left to advance.
  defp advance_durations(character, system, key, step) do
    case find_entry(character, key) do
      nil -> character
      entry -> advance_entry(character, system, entry, step)
    end
  end

  defp advance_entry(character, system, entry, step) do
    key = AppliedConcept.key(entry)
    durations = entry.durations || default_durations(system, system.concept_metadata[key])
    running = for duration <- durations, {:running, d} <- [step.(duration)], do: d

    cond do
      running == durations -> character
      running == [] -> delete_entry(system, character, key)
      true -> put_entry(character, key, entry.level, running)
    end
  end

  defp reduce_level(character, system, key, event_id) do
    reductions = AppliedRules.reduced_on(system.concept_metadata[key])
    amount = for {^event_id, n} <- reductions, reduce: 0, do: (sum -> sum + n)

    case find_entry(character, key) do
      %AppliedConcept{level: level} when amount > 0 and level <= amount ->
        delete_entry(system, character, key)

      %AppliedConcept{level: level, durations: durations} when amount > 0 ->
        put_entry(character, key, level - amount, durations)

      _ ->
        character
    end
  end

  defp find_entry(%Character{applied_concepts: applied}, key),
    do: Enum.find(applied, &(AppliedConcept.key(&1) == key))

  @doc false
  # Takes a concept off the character's applied list, with the answers to
  # its choices and to the choices of every concept the character has only
  # through it. Most states with a choice make it afresh each time (hex's
  # ability, enlarge or reduce), so applying it again asks again. Answers
  # under concepts the character still has some other way are kept.
  @spec delete_entry(struct(), Character.t(), {String.t(), String.t()}) :: Character.t()
  def delete_entry(system, %Character{applied_concepts: applied} = character, key) do
    removed = %{
      character
      | applied_concepts: Enum.reject(applied, &(AppliedConcept.key(&1) == key))
    }

    lost =
      MapSet.difference(
        Effects.held_concepts(system, character),
        Effects.held_concepts(system, removed)
      )

    %{removed | decisions: Enum.reject(removed.decisions, &MapSet.member?(lost, &1.scope))}
  end

  @doc """
  The `{type_id, concept_id}` keys of the character's applied concepts
  that the system can apply, each once. An entry for a concept the system
  no longer declares, or of a type it no longer lists as appliable, is
  left out.

  The library keeps one entry per concept, but a hand-edited save can
  hold two. Listing the key once keeps every walk over the applied
  concepts from handling that concept twice (counting an event or
  passing time against its first entry twice, listing its choices twice).
  """
  def active_keys(%LoadedSystem{} = system, %Character{} = character) do
    for entry <- character.applied_concepts,
        key = AppliedConcept.key(entry),
        AppliedRules.appliable?(system, entry.type),
        Map.has_key?(system.concept_metadata, key),
        uniq: true,
        do: key
  end

  @doc """
  The effects through which the character's applied list reaches each
  applied concept's `level` node. They're fixed values with no source, so
  they add nothing to the DAG.
  """
  def level_effects(%LoadedSystem{} = system, %Character{} = character) do
    field = Vocabulary.applied_fields().level

    for %AppliedConcept{type: type, id: id, level: level} <- character.applied_concepts,
        AppliedRules.appliable?(system, type),
        Map.has_key?(system.nodes, {type, id, field}),
        do: %Effect{source: nil, target: {type, id, field}, value: level}
  end

  defp check_appliable(system, type_id) do
    if AppliedRules.appliable?(system, type_id),
      do: :ok,
      else: {:error, {:not_appliable, type_id}}
  end

  defp fetch_concept(system, key) do
    case Map.fetch(system.concept_metadata, key) do
      {:ok, meta} -> {:ok, meta}
      :error -> {:error, {:unknown_concept, key}}
    end
  end
end
