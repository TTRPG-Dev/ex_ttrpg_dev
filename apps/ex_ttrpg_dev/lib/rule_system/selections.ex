defmodule ExTTRPGDev.RuleSystem.Selections do
  @moduledoc """
  Every route by which a concept can come to be selected, read once from
  the loaded concept metadata: the one answer to "which concepts can a
  character hold, and how?" for the load's checks.

  A rule about where a concept may come from (`pc_available = false`,
  "only by applying", "only into the inventory") is a filter over these
  selections, not another walk over concepts' `choices`.

  Each `%Selection{}` is one place that selects concepts of one `type`:

  - `route` — how it selects:
    - `:choice` — a concept's choice (`from`'s `choices.<id>`)
    - `:inventory_choice` — a choice with `grants_to = "inventory"`, which
      selects items rather than making the concept active
    - `:table_choice` — a choice that rolls on a table (`type = "table"`);
      `options` names the table, and what it selects are the table's
      concept entries (see `concepts/3`)
    - `:table_entry` — a concept entry of a table (`from` is the table)
    - `:creature` — an instantiable concept (one with `fixed_values`),
      which selects itself
    - `:creature_decision` — one of an instantiable concept's `decisions`
    - `:building_choice` — a character building choice
      (`[[character_choice]]`; `from` is `nil`)
    - `:progression` — a selection progression (a `character_progression`
      with a `type`)
    - `:grant` — one of a concept's `grants`
  - `from` — the concept doing the selecting, or `nil` for a building
    choice
  - `path` — where, for error messages: `"background('acolyte').choices.feat"`
  - `type` — the concept type selected
  - `options` — the concept ids it can select: a list, or `:any` for every
    concept of `type` (a choice without `options`, a building choice, a
    progression). `concepts/3` expands it.
  - `filter` — a choice's `filter` (see `ExTTRPGDev.RuleSystem.OptionFilter`),
    which `concepts/3` applies to its options, or `nil`.

  The metadata needn't be validated: malformed choices, entries and
  decisions are left out, for their own checks to report.
  """

  alias ExTTRPGDev.RuleSystem.{GrantRules, InstanceRules, OptionFilter, Vocabulary}

  @table_type Vocabulary.table_type()
  @progression_type Vocabulary.progression_type()

  defmodule Selection do
    @moduledoc """
    One place that selects concepts of one type; see
    `ExTTRPGDev.RuleSystem.Selections` for each field.
    """
    @enforce_keys [:route, :from, :path, :type, :options]
    defstruct [:route, :from, :path, :type, :options, filter: nil]

    @type route ::
            :choice
            | :inventory_choice
            | :table_choice
            | :table_entry
            | :creature
            | :creature_decision
            | :building_choice
            | :progression
            | :grant

    @type t :: %__MODULE__{
            route: route(),
            from: {String.t(), String.t()} | nil,
            path: String.t(),
            type: String.t(),
            options: [term()] | :any,
            filter: map() | nil
          }
  end

  @doc """
  Every selection in the system: each concept's, in concept order (its
  choices in choice order, then what it selects itself, then its grants),
  then the building choices of `building_types`, in type order.
  """
  @spec all(map(), [String.t()]) :: [Selection.t()]
  def all(concept_metadata, building_types) do
    by_concepts =
      concept_metadata
      |> Enum.sort()
      |> Enum.flat_map(fn {key, meta} -> of_concept(key, meta) end)

    building =
      for type <- Enum.sort(building_types),
          do: %Selection{
            route: :building_choice,
            from: nil,
            path: "the character_choice of #{type}",
            type: type,
            options: :any
          }

    by_concepts ++ building
  end

  @doc """
  The selections concept `key` makes, in the order `all/2` lists them.
  """
  @spec of(map(), {String.t(), String.t()}) :: [Selection.t()]
  def of(concept_metadata, key) do
    case Map.fetch(concept_metadata, key) do
      {:ok, meta} -> of_concept(key, meta)
      :error -> []
    end
  end

  @doc """
  The concepts, as `{type_id, concept_id}`, a selection can select: its
  options, every concept of its type for `:any`, and for a table choice
  the table's concept entries. A choice's `filter` narrows them, reading
  each type's level field from `level_fields` (`RuleModule.level_fields/1`).
  """
  @spec concepts(Selection.t(), map(), %{String.t() => String.t()}) :: [{String.t(), term()}]
  def concepts(%Selection{route: :table_choice, options: [table_id]}, concept_metadata, _),
    do: table_entries(concept_metadata[{@table_type, table_id}])

  def concepts(%Selection{type: type, filter: filter} = selection, concept_metadata, level_fields) do
    selection
    |> option_ids(concept_metadata)
    |> OptionFilter.filter_ids({type, level_fields[type]}, concept_metadata, filter)
    |> Enum.map(&{type, &1})
  end

  defp option_ids(%Selection{type: type, options: :any}, concept_metadata),
    do: for({{^type, id}, _meta} <- Enum.sort(concept_metadata), do: id)

  defp option_ids(%Selection{options: options}, _concept_metadata), do: options

  @doc """
  The concepts concept `key`'s choices could make active: its choices'
  and table choices' concepts. Inventory choices select items, which make
  no choices, so they're left out, as is everything `key` selects other
  than through a choice (its grants, a progression's options). Filters
  read `level_fields`, as in `concepts/3`.
  """
  @spec choice_targets(map(), {String.t(), String.t()}, %{String.t() => String.t()}) ::
          [{String.t(), term()}]
  def choice_targets(concept_metadata, key, level_fields) do
    for %Selection{route: route} = selection <- of(concept_metadata, key),
        route in [:choice, :table_choice],
        {_type, id} = concept <- concepts(selection, concept_metadata, level_fields),
        is_binary(id),
        do: concept
  end

  @doc """
  The ids of `type_id`'s root concepts: those no choice of the type names
  among its declared options, so a character can only start with them, not
  reach them through another concept's choice. `pc_available` isn't
  applied here (see `ExTTRPGDev.Characters.root_concept_ids/2`).
  """
  @spec root_ids(map(), String.t()) :: [String.t()]
  def root_ids(concept_metadata, type_id) do
    sub_ids =
      for %Selection{route: route, type: ^type_id, options: options} when is_list(options) <-
            all(concept_metadata, []),
          route in [:choice, :inventory_choice],
          id <- options,
          into: MapSet.new(),
          do: id

    for {{^type_id, id}, _meta} <- Enum.sort(concept_metadata),
        not MapSet.member?(sub_ids, id),
        do: id
  end

  defp of_concept({type_id, id} = key, meta) do
    path = "#{type_id}('#{id}')"
    choices(key, path, meta) ++ own(key, path, meta) ++ grants(key, path, meta)
  end

  defp choices(key, path, meta) do
    for {choice_id, %{"type" => type} = choice} <- Enum.sort(map(meta["choices"])),
        is_binary(type),
        do: choice_selection(key, "#{path}.choices.#{choice_id}", type, choice)
  end

  defp choice_selection(key, path, @table_type, choice),
    do: %Selection{
      route: :table_choice,
      from: key,
      path: path,
      type: @table_type,
      options: [choice["table"]]
    }

  defp choice_selection(key, path, type, choice),
    do: %Selection{
      route: if(choice["grants_to"] == "inventory", do: :inventory_choice, else: :choice),
      from: key,
      path: path,
      type: type,
      options: declared_options(choice),
      filter: choice_filter(choice)
    }

  defp declared_options(%{"options" => options}) when is_list(options), do: options

  defp declared_options(_choice), do: :any

  # A malformed filter is left for its own check to report.
  defp choice_filter(%{"filter" => filter}) when is_map(filter), do: filter
  defp choice_filter(_choice), do: nil

  defp own({@progression_type, _id} = key, path, %{"type" => type}) when is_binary(type),
    do: [%Selection{route: :progression, from: key, path: path, type: type, options: :any}]

  defp own({@table_type, _id} = key, path, %{"entries" => entries}) when is_list(entries) do
    for %{"type" => type} = entry <- entries,
        is_binary(type),
        do: %Selection{
          route: :table_entry,
          from: key,
          path: path <> ".entries",
          type: type,
          options: [entry["id"]]
        }
  end

  defp own({type_id, id} = key, path, meta) do
    if InstanceRules.instantiable?(meta) do
      creature = %Selection{
        route: :creature,
        from: key,
        path: path <> " (instantiable)",
        type: type_id,
        options: [id]
      }

      [creature | decisions(key, path, meta)]
    else
      []
    end
  end

  # InstanceRules.validate/3 reports malformed decisions.
  defp decisions(key, path, meta) do
    for %{"choice" => choice, "selection" => selection} <- list(meta["decisions"]),
        is_binary(choice),
        do: %Selection{
          route: :creature_decision,
          from: key,
          path: path <> ".decisions",
          type: choice,
          options: [selection]
        }
  end

  defp grants(key, path, meta) do
    for %{type: type, id: id} <- GrantRules.grants(meta),
        do: %Selection{
          route: :grant,
          from: key,
          path: path <> ".grants",
          type: type,
          options: [id]
        }
  end

  defp table_entries(%{"entries" => entries}) when is_list(entries),
    do: for(%{"type" => type, "id" => id} <- entries, do: {type, id})

  defp table_entries(_meta), do: []

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  defp map(value) when is_map(value), do: value
  defp map(_value), do: %{}
end
