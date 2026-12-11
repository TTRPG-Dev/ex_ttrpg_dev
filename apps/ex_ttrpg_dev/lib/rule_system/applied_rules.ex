defmodule ExTTRPGDev.RuleSystem.AppliedRules do
  @moduledoc """
  Reads and validates a system's appliable concepts (see "Applied
  concepts" in `ExTTRPGDev.RuleSystem.Loader`): which concept types can be
  applied to a character, how many levels a concept has, and the nodes
  the loader synthesizes on them.

  The readers tolerate the partial module maps hand-built systems carry,
  and assume metadata the loader has validated.
  """

  alias ExTTRPGDev.RuleSystem.{Effect, InstanceRules, TimeRules, Vocabulary}

  @levels_key Vocabulary.levels_key()
  @ends_on_key Vocabulary.ends_on_key()
  @reduced_on_key Vocabulary.reduced_on_key()
  @lasts_key Vocabulary.lasts_key()
  @event_type Vocabulary.event_type()
  @progression_type Vocabulary.progression_type()
  @table_type Vocabulary.table_type()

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
  concept (its own type, or a root decision in its `decisions`).

  A selected concept is active through the selecting decision, but its
  `level` and `applied` nodes read the applied list, so they'd report it
  as not applied, and `remove_concept/4` couldn't take it away. Returns
  `:ok` or `{:error, {:appliable_concept_selected, message}}`.
  """
  @spec validate_not_selected(map(), [String.t()]) :: :ok | {:error, term()}
  def validate_not_selected(_concept_metadata, []), do: :ok

  def validate_not_selected(concept_metadata, appliable_types) do
    appliable? = &(&1 in appliable_types)

    concept_metadata
    |> Enum.sort()
    |> Enum.flat_map(fn {key, meta} -> selections(key, meta) end)
    |> Enum.find_value(:ok, fn {path, type} ->
      if appliable?.(type) do
        {:error,
         {:appliable_concept_selected,
          "#{path} selects a #{inspect(type)} concept, which can only be applied to a " <>
            "character (it's one of the system's appliable_concept_types)"}}
      end
    end)
  end

  # Every concept type a concept's metadata selects from, with where.
  defp selections({type_id, id} = key, meta) do
    path = "#{type_id}('#{id}')"

    choices =
      for {choice_id, %{"type" => type}} <- Enum.sort(Map.get(meta, "choices", %{})),
          type != @table_type,
          is_binary(type),
          do: {"#{path}.choices.#{choice_id}", type}

    choices ++ own_selections(key, path, meta)
  end

  defp own_selections({@progression_type, _id}, path, %{"type" => type}) when is_binary(type),
    do: [{path, type}]

  defp own_selections({@table_type, _id}, path, %{"entries" => entries}) when is_list(entries),
    do: for(%{"type" => type} <- entries, is_binary(type), do: {path <> ".entries", type})

  defp own_selections({type_id, _id}, path, meta) do
    if InstanceRules.instantiable?(meta) do
      decided =
        for {choice, _selection} <- safe_decisions(meta), do: {path <> ".decisions", choice}

      [{path <> " (instantiable)", type_id} | decided]
    else
      []
    end
  end

  # InstanceRules.validate/2 reports malformed decisions; skip them here.
  defp safe_decisions(meta) do
    for %{"choice" => choice, "selection" => selection} <- Map.get(meta, "decisions", []),
        is_binary(choice),
        do: {choice, selection}
  end
end
