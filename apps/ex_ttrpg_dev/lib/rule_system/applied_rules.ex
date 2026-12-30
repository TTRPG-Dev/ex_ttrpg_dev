defmodule ExTTRPGDev.RuleSystem.AppliedRules do
  @moduledoc """
  Reads and validates a system's appliable concepts (see "Applied
  concepts" below): which concept types can be applied to a character, how
  many levels a concept has, and the nodes the loader synthesizes on them.
  Applying and removing them is `ExTTRPGDev.Characters.apply_concept/5` and
  `remove_concept/4`.

  The readers tolerate the partial module maps hand-built systems carry,
  and assume metadata the loader has validated.

  ## Applied concepts

  Concepts of the types a system lists in `appliable_concept_types` (see
  `ExTTRPGDev.RuleSystem.RuleModule`) can be applied to a character and
  removed again: conditions (poisoned, prone), states (raging), exhaustion.
  While applied, a concept is active like one chosen through a decision:
  its `contributes`, its metadata and its decided choices apply. See
  `ExTTRPGDev.Characters.apply_concept/5`. Keys:

  - `"levels"` *(positive integer, optional)* — the concept has levels
    `1..levels` (exhaustion's 6): applying it gains or loses levels, or
    sets one. Without
    it the concept is applied or not.
  - `"ends_on"` *(list, optional)* — the events that end the concept (`"event"`
    concepts, see `ExTTRPGDev.RuleSystem.ResourceRules`): an event ID, which ends it on the event's first
    occurrence, or `{event = id, after = n}`, which ends it on the `n`th (a
    positive integer). With several entries, whichever comes first ends it.
    It's a default: applying the concept may give another. A turn boundary
    is an event the content declares (`[event.turn_start]`), so "until the
    start of your next turn" is `ends_on = [{event = "turn_start", after = 1}]`.
    Without it the concept stays applied until removed. See
    `ExTTRPGDev.Characters.trigger_event/3`.
  - `"lasts"` *(`{amount = n, unit = id}`, optional)* — how long the
    concept lasts in time (see `ExTTRPGDev.RuleSystem.TimeRules`), e.g. *mage armor*'s
    `{amount = 8, unit = "hour"}`. It counts down as the caller passes
    time (`ExTTRPGDev.Characters.pass_time/4`), and is a default like
    `ends_on`. With both, whichever comes first ends the concept. Needs a
    system with time units.
  - `"reduced_on"` *(list of `{event = id, amount = n}`, optional)* — on a
    concept with `levels`, the events that lower its level by `amount` (a
    positive integer), removing it at 0: exhaustion's
    `reduced_on = [{event = "long_rest", amount = 1}]`.

  Found on a concept of any other type, these keys fail the load (see
  `ExTTRPGDev.RuleSystem.FieldRules`). An `ends_on` or `reduced_on` naming an event the system doesn't
  declare, or otherwise malformed, fails the load with
  `{:invalid_ends_on, message}` or `{:invalid_reduced_on, message}`, as
  does a `reduced_on` on a concept without `levels`. A `lasts` naming an
  undeclared unit, with an amount that isn't a positive integer, or in a
  system without time units fails it with `{:invalid_lasts, message}`.

  The loader adds these nodes to every concept of an appliable type, so
  formulas, including `when` conditions, can read the character's state
  (e.g. `when = "condition('exhaustion').level >= 3"`):

  - `level` — an accumulator, base `0`, that the character's applied list
    contributes to: the applied level, `1` for a concept without levels,
    and `0` when it isn't applied.
  - `applied` — `level >= 1`, a boolean.

  These field names are reserved on those concepts: authoring a node with
  one of them fails the load with `{:reserved_applied_field, ref}`, and
  contributing to one (through `contributes` or `metadata_contributions`)
  fails it with `{:applied_field_contribution, message}`. A `levels` that
  isn't a positive integer fails it with `{:invalid_levels, message}`.

  A concept of an appliable type is the character's only by being applied.
  Selecting one any other way (a choice or progression of that type, a
  table entry naming one, an instantiable concept of that type or with
  such a root decision) would make it active while its `applied` node
  reads `false` and `remove_concept/4` couldn't take it away, so it fails
  the load with `{:appliable_concept_selected, message}`.
  """

  alias ExTTRPGDev.RuleSystem.{Effect, Selections, TimeRules, Vocabulary}
  alias ExTTRPGDev.RuleSystem.Selections.Selection

  @levels_key Vocabulary.levels_key()
  @ends_on_key Vocabulary.ends_on_key()
  @reduced_on_key Vocabulary.reduced_on_key()
  @lasts_key Vocabulary.lasts_key()
  @event_type Vocabulary.event_type()
  # The routes validate_not_selected/2 refuses for an appliable concept. A
  # table choice selects through its table's entries, checked as entries;
  # a building choice of an appliable type is refused by the loader, and a
  # grant of one by GrantRules.
  @selecting_routes [
    :choice,
    :inventory_choice,
    :progression,
    :table_entry,
    :creature,
    :creature_decision
  ]

  @doc """
  The system's appliable concept types, from its module (a
  `ExTTRPGDev.RuleSystem.RuleModule`, or anything carrying one under
  `:module`). Empty when it declares none.
  """
  @spec appliable_types(term()) :: [String.t()]
  def appliable_types(%{module: module}), do: appliable_types(module)
  def appliable_types(%{appliable_concept_types: types}) when is_list(types), do: types
  def appliable_types(_), do: []

  @doc "Whether concepts of `type_id` can be applied in the system."
  @spec appliable?(term(), String.t()) :: boolean()
  def appliable?(system_or_module, type_id), do: type_id in appliable_types(system_or_module)

  @doc """
  How many levels an appliable concept has (its `levels` key), or `nil`
  for a concept that is applied or not.
  """
  @spec levels(map()) :: pos_integer() | nil
  def levels(meta), do: Map.get(meta, @levels_key)

  @typedoc """
  How applying a concept changes its level: apply a concept without
  levels, set a leveled one's level, or add to it (negative to lose
  levels).
  """
  @type level_change :: :applied | {:set, pos_integer()} | {:add, integer()}

  @doc """
  The level change applying a concept with `levels` (`nil` for one
  without) asks for, given a `level` to set and `add_levels` to add (each
  `nil` when not given). A leveled concept needs exactly one of them; one
  without levels takes neither.

  Returns `{:ok, change}` or `{:error, reason}`, where `reason` is
  `:conflicting_level_options`, `:not_leveled`, `:level_required`,
  `{:invalid_level, level}` (not an integer in `1..levels`) or
  `{:invalid_add_levels, n}` (not a non-zero integer).
  """
  @spec level_change(pos_integer() | nil, term(), term()) ::
          {:ok, level_change()} | {:error, term()}
  def level_change(_levels, level, add) when not is_nil(level) and not is_nil(add),
    do: {:error, :conflicting_level_options}

  def level_change(nil, nil, nil), do: {:ok, :applied}
  def level_change(nil, _level, _add), do: {:error, :not_leveled}
  def level_change(_levels, nil, nil), do: {:error, :level_required}

  def level_change(levels, level, nil) do
    if is_integer(level) and level >= 1 and level <= levels,
      do: {:ok, {:set, level}},
      else: {:error, {:invalid_level, level}}
  end

  def level_change(_levels, nil, add) do
    if is_integer(add) and add != 0,
      do: {:ok, {:add, add}},
      else: {:error, {:invalid_add_levels, add}}
  end

  @doc """
  Checks a concept's `levels` key: absent, or a positive integer. Returns
  `:ok` or `{:error, {:invalid_levels, message}}`.
  """
  @spec check_levels(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def check_levels(type_id, concept_id, meta) do
    case levels(meta) do
      nil ->
        :ok

      n when is_integer(n) and n >= 1 ->
        :ok

      other ->
        {:error,
         {:invalid_levels,
          "#{type_id}('#{concept_id}').#{@levels_key} must be a positive integer, " <>
            "got: #{inspect(other)}"}}
    end
  end

  @typedoc """
  A parsed `ends_on`: the events that end a concept, each with how many
  occurrences it takes (`1` for a bare event name).
  """
  @type ends_on :: [{event_id :: String.t(), occurrences :: pos_integer()}]

  @doc """
  A concept's own `ends_on`, parsed (see `parse_ends_on/2`): empty when it
  has none, so it stays applied until removed. Assumes validated metadata.
  """
  @spec ends_on(map()) :: ends_on()
  def ends_on(meta) do
    {:ok, parsed} = parse_ends_on(Map.get(meta, @ends_on_key, []), nil)
    parsed
  end

  @doc """
  Parses an `ends_on` list: each entry is an event ID (ends on its first
  occurrence) or `%{"event" => id, "after" => n}` (ends on its `n`th, a
  positive integer). `events` is the set of declared event IDs the entries
  must name, or `nil` to skip that check.

  Returns `{:ok, ends_on}` or `{:error, reason}`, where `reason` is
  `{:not_a_list, value}`, `{:invalid_entry, entry}` or
  `{:unknown_event, event_id}`.
  """
  @spec parse_ends_on(term(), MapSet.t() | nil) :: {:ok, ends_on()} | {:error, term()}
  def parse_ends_on(entries, events) when is_list(entries) do
    Enum.reduce_while(entries, {:ok, []}, fn entry, {:ok, acc} ->
      with {:ok, {event_id, _after} = parsed} <- parse_ends_on_entry(entry),
           :ok <- check_known_event(event_id, events) do
        {:cont, {:ok, [parsed | acc]}}
      else
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, parsed} -> {:ok, Enum.reverse(parsed)}
      error -> error
    end
  end

  def parse_ends_on(other, _events), do: {:error, {:not_a_list, other}}

  defp parse_ends_on_entry(event_id) when is_binary(event_id), do: {:ok, {event_id, 1}}

  defp parse_ends_on_entry(%{"event" => event_id, "after" => n} = entry)
       when map_size(entry) == 2 and is_binary(event_id) and is_integer(n) and n >= 1,
       do: {:ok, {event_id, n}}

  defp parse_ends_on_entry(entry), do: {:error, {:invalid_entry, entry}}

  defp check_known_event(_event_id, nil), do: :ok

  defp check_known_event(event_id, events) do
    if MapSet.member?(events, event_id), do: :ok, else: {:error, {:unknown_event, event_id}}
  end

  @doc """
  Describes an error from `parse_ends_on/2` for a message, given where the
  `ends_on` came from.
  """
  @spec describe_ends_on_error(String.t(), term()) :: String.t()
  def describe_ends_on_error(path, {:not_a_list, other}),
    do: "#{path} must be a list, got: #{inspect(other)}"

  def describe_ends_on_error(path, {:invalid_entry, entry}) do
    "#{path} entries must be an event ID or {event, after} with a positive integer " <>
      "after, got: #{inspect(entry)}"
  end

  def describe_ends_on_error(path, {:unknown_event, event_id}),
    do: "#{path} names #{inspect(event_id)}, which isn't a declared #{@event_type}"

  @doc """
  A leveled concept's `reduced_on`: the events that lower its level, each
  with by how much. Empty when it has none. Assumes validated metadata.
  """
  @spec reduced_on(map()) :: [{event_id :: String.t(), amount :: pos_integer()}]
  def reduced_on(meta) do
    for %{"event" => event_id, "amount" => amount} <- Map.get(meta, @reduced_on_key, []),
        do: {event_id, amount}
  end

  @doc """
  Checks every appliable concept's `ends_on` and `reduced_on` against the
  system's events, and its `lasts` against its time units. `reduced_on`
  needs a concept with `levels`.

  Returns `:ok`, or the first problem found: `{:invalid_ends_on, message}`,
  `{:invalid_reduced_on, message}` or `{:invalid_lasts, message}`.
  """
  @spec validate_durations(map(), [String.t()]) :: :ok | {:error, term()}
  def validate_durations(concept_metadata, appliable_types) do
    known = %{
      events: for({{@event_type, id}, _meta} <- concept_metadata, into: MapSet.new(), do: id),
      units: TimeRules.units(concept_metadata)
    }

    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {{type_id, id}, meta} ->
      if type_id in appliable_types, do: check_duration_keys("#{type_id}('#{id}')", meta, known)
    end)
  end

  defp check_duration_keys(path, meta, known) do
    check_ends_on(path, meta, known.events) || check_reduced_on(path, meta, known.events) ||
      check_lasts(path, meta, known.units)
  end

  @doc """
  A concept's own `lasts` in base units (see
  `ExTTRPGDev.RuleSystem.TimeRules`), or `nil` when it has none. Assumes
  validated metadata.
  """
  @spec lasts(map(), %{String.t() => pos_integer()}) :: pos_integer() | nil
  def lasts(meta, units) do
    case Map.fetch(meta, @lasts_key) do
      {:ok, lasts} -> elem(TimeRules.parse_amount(lasts, units), 1)
      :error -> nil
    end
  end

  defp check_lasts(path, meta, units) do
    with {:ok, lasts} <- Map.fetch(meta, @lasts_key),
         {:error, reason} <- TimeRules.parse_amount(lasts, units) do
      {:error, {:invalid_lasts, TimeRules.describe_amount_error("#{path}.#{@lasts_key}", reason)}}
    else
      _ -> nil
    end
  end

  defp check_ends_on(path, meta, events) do
    with {:ok, entries} <- Map.fetch(meta, @ends_on_key),
         {:error, reason} <- parse_ends_on(entries, events) do
      {:error, {:invalid_ends_on, describe_ends_on_error("#{path}.#{@ends_on_key}", reason)}}
    else
      _ -> nil
    end
  end

  defp check_reduced_on(path, meta, events) do
    path = "#{path}.#{@reduced_on_key}"

    case Map.fetch(meta, @reduced_on_key) do
      :error ->
        nil

      {:ok, _entries} when not is_map_key(meta, @levels_key) ->
        reduced_on_error(
          "#{path} is set, but the concept has no levels to lower (it needs levels = n); " <>
            "use #{@ends_on_key} to end a concept without levels"
        )

      {:ok, entries} when is_list(entries) ->
        Enum.find_value(entries, &check_reduction(path, &1, events))

      {:ok, other} ->
        reduced_on_error("#{path} must be a list, got: #{inspect(other)}")
    end
  end

  defp check_reduction(path, entry, events) do
    with {:ok, event_id} <- reduction_event(entry),
         {:error, reason} <- check_known_event(event_id, events) do
      reduced_on_error(describe_ends_on_error(path, reason))
    else
      :ok ->
        nil

      :error ->
        reduced_on_error(
          "#{path} entries must be {event, amount} with a positive integer amount, " <>
            "got: #{inspect(entry)}"
        )
    end
  end

  defp reduction_event(%{"event" => event_id, "amount" => amount} = entry)
       when map_size(entry) == 2 and is_integer(amount) and amount >= 1,
       do: {:ok, event_id}

  defp reduction_event(_entry), do: :error

  defp reduced_on_error(message), do: {:error, {:invalid_reduced_on, message}}

  @doc """
  Checks that no content contributes to the nodes the loader synthesizes
  on appliable concepts (`level`, `applied`), through a `contributes` entry
  or `metadata_contributions` (`effects`). A choice's `contributes_field`
  can't reach them: a choice of an appliable type is refused by
  `validate_not_selected/2`.

  Those nodes report whether the character has the concept applied, which
  only applying and removing it may change: a contribution would make a
  concept read as applied while its effects don't apply. Returns `:ok` or
  `{:error, {:applied_field_contribution, message}}`.
  """
  @spec validate_contributions([Effect.t()], [String.t()]) :: :ok | {:error, term()}
  def validate_contributions(effects, appliable_types) do
    reserved = MapSet.new(Map.values(Vocabulary.applied_fields()))
    reserved? = fn type, field -> type in appliable_types and MapSet.member?(reserved, field) end

    Enum.find_value(effects, :ok, fn %Effect{target: target} = effect ->
      with {type, id, field} <- target,
           true <- reserved?.(type, field) do
        contribution_error("#{type}('#{id}').#{field}", describe_source(effect))
      else
        _ -> nil
      end
    end)
  end

  defp describe_source(%Effect{source: {type_id, concept_id}}), do: "#{type_id}('#{concept_id}')"
  defp describe_source(%Effect{source: source}), do: inspect(source)

  defp contribution_error(ref, source) do
    {:error,
     {:applied_field_contribution,
      "#{source} contributes to #{ref}, which reports whether the concept is applied; " <>
        "apply the concept to the character instead"}}
  end

  @doc """
  Checks that nothing selects a concept of an appliable type other than
  applying it: a choice, a progression, a table entry, or an instantiable
  concept (its own type, or a root decision in its `decisions`), as
  `ExTTRPGDev.RuleSystem.Selections` lists them.

  A selected concept is active through the selecting decision, but its
  `level` and `applied` nodes read the applied list, so they'd report it
  as not applied, and `remove_concept/4` couldn't take it away. Returns
  `:ok` or `{:error, {:appliable_concept_selected, message}}`.
  """
  @spec validate_not_selected(map(), [String.t()]) :: :ok | {:error, term()}
  def validate_not_selected(_concept_metadata, []), do: :ok

  def validate_not_selected(concept_metadata, appliable_types) do
    concept_metadata
    |> Selections.all([])
    |> Enum.find_value(:ok, fn %Selection{route: route, path: path, type: type} ->
      if route in @selecting_routes and type in appliable_types do
        {:error,
         {:appliable_concept_selected,
          "#{path} selects a #{inspect(type)} concept, which can only be applied to a " <>
            "character (it's one of the system's appliable_concept_types)"}}
      end
    end)
  end
end
