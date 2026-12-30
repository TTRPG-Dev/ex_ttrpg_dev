defmodule ExTTRPGDev.RuleSystem.GrantRules do
  @moduledoc """
  Reads and validates concept `grants` (see "Grants" below): the concepts a
  concept makes active while it is active itself and each grant's `when`
  holds.

  Whether a grant holds is only known once the character is evaluated, so
  the loader gives every granted concept a `granted` accumulator, base 0.
  Each grant of an active concept contributes 1 to it, under the grant's
  `when` (see `ExTTRPGDev.Characters.Effects`). What the granted concept
  brings (its contributions, its answered choices' contributions and
  concepts, its own grants) applies only while that node is at least 1,
  so it depends on the node; `edges/2` gives `ExTTRPGDev.RuleSystem.Graph`
  those dependencies, and a grant whose `when` reads something the
  granted concept changes is a cycle.

  The readers assume metadata `validate/4` has accepted, except
  `grants/1`, which skips malformed entries so the loader can add nodes
  before validation reports them.

  ## Grants

  A concept may grant other concepts while it is active: class and
  subclass features gained at a level, a racial trait's spell at 5th
  level. `"grants"` *(list, optional)* lists them, each
  `{type = type_id, id = concept_id, when = formula}`:

  ```toml
  [class.barbarian]
  grants = [
    {type = "class_feature", id = "rage", when = "class('barbarian').level >= 1"},
    {type = "class_feature", id = "extra_attack", when = "class('barbarian').level >= 5"},
  ]
  ```

  A granted concept is active while the concept granting it is active and
  the grant's `when` holds (without `when`, always while the granting
  concept is active), so its `contributes`, metadata and roll modifiers
  apply and it's listed with the character's active concepts
  (`ExTTRPGDev.Characters.active_concepts/2`). Its choices are listed by
  `ExTTRPGDev.Characters.pending_choices/3` once it is granted, and the
  concepts its decided choices select are active while it is. Grants
  nest: a granted concept's own grants hold while it is granted. When a
  grant stops holding, every `ExTTRPGDev.Characters` function that
  changes a character deletes the answers under the concept (and under
  what its choices selected), so granting it again asks them afresh; until
  then they apply nothing.

  The loader adds a `granted` accumulator, base `0`, to every granted
  concept; each grant that holds contributes 1 to it, so formulas can read
  whether a concept is granted (`class_feature('rage').granted >= 1`).
  What a granted concept brings depends on that node, and the node on what
  `when` reads, so a `when` that reads something the granted concept (or
  any concept its choices could select, or anything it grants) changes is a
  cycle, and fails the load with `{:cycle_detected, message}`.

  The load fails with `{:invalid_grants, message}` on a `grants` that
  isn't a list of tables with only `type`, `id` and `when`, on a grant of
  a concept the system doesn't define, on a `when` that isn't a formula
  string, doesn't parse or reads a node the system doesn't have, on a
  grant declared on a concept of a reserved type or an inventory type
  (neither is ever active), and on a grant of a concept of a reserved
  type, the system's `class_concept_type` or an appliable type (each is
  the character's another way).

  ## Granting an item

  A grant may name a concept of an inventory type (a racial trait's spell):
  it isn't made active, but carried. While the grant holds the character
  has an item of it, whose `source` is the granting concept; when the
  grant lapses the item is removed, and when it holds again an item comes
  back with its type's default fields. Every `ExTTRPGDev.Characters`
  function that changes a character keeps them in step, as it prunes
  lapsed answers (`ExTTRPGDev.Characters.GrantedItems`). `granted` is
  reserved on granted concepts: authoring a node by that name fails the
  load with `{:reserved_granted_field, ref}`, and contributing to one with
  `{:granted_field_contribution, message}`.
  """

  alias ExTTRPGDev.RuleSystem.{Effect, Expression, Node, Selections, Vocabulary}

  @grants_key Vocabulary.grants_key()
  @granted_field Vocabulary.granted_field()
  @entry_keys ~w(type id when)

  @typedoc "One grant: the granted concept, and the formula that must hold (`nil`: always)."
  @type grant :: %{type: String.t(), id: String.t(), when: String.t() | nil}

  @doc """
  A concept's grants, from its metadata. Entries that aren't a table with
  a string `type` and `id` are left out.
  """
  @spec grants(map()) :: [grant()]
  def grants(meta) do
    case Map.get(meta, @grants_key) do
      entries when is_list(entries) ->
        for %{"type" => type, "id" => id} = entry <- entries,
            is_binary(type) and is_binary(id),
            do: %{type: type, id: id, when: entry["when"]}

      _ ->
        []
    end
  end

  @doc "The key of the `granted` node of a granted concept."
  @spec granted_key({String.t(), String.t()}) :: Effect.node_key()
  def granted_key({type, id}), do: {type, id, @granted_field}

  @doc """
  The concepts some concept grants that the system defines, each once.
  """
  @spec granted_concepts(map()) :: MapSet.t({String.t(), String.t()})
  def granted_concepts(concept_metadata) do
    for {_key, meta} <- concept_metadata,
        %{type: type, id: id} <- grants(meta),
        Map.has_key?(concept_metadata, {type, id}),
        into: MapSet.new(),
        do: {type, id}
  end

  @doc """
  Adds a `granted` accumulator, base `"0"`, to every granted concept of
  the loader's `data`. A granted concept that already has a node by that
  name fails with `{:error, {:reserved_granted_field, ref}}`.
  """
  @spec add_granted_nodes(map()) :: {:ok, map()} | {:error, term()}
  def add_granted_nodes(data) do
    keys = data.concept_metadata |> granted_concepts() |> Enum.map(&granted_key/1)

    case Enum.find(keys, &Map.has_key?(data.nodes, &1)) do
      nil ->
        nodes = Map.new(keys, &{&1, %Node{type: :accumulator, base: "0"}})
        {:ok, %{data | nodes: Map.merge(data.nodes, nodes)}}

      key ->
        {:error, {:reserved_granted_field, ref(key)}}
    end
  end

  @doc """
  Checks every concept's `grants`, and that nothing contributes to a
  `granted` node:

  - `grants` is a list of tables, each with only `type`, `id` and `when`
  - `type` and `id` name a concept the system defines, of a type outside
    `not_grantable`
  - the declaring concept's type is outside `not_granting`
  - `when`, if given, is a formula string that parses and reads only
    nodes the system has

  Returns `:ok` or `{:error, reason}`, where `reason` is
  `{:invalid_grants, message}` or `{:granted_field_contribution, message}`.
  """
  @spec validate(map(), map(), [Effect.t()], %{
          not_granting: [String.t()],
          not_grantable: [String.t()]
        }) :: :ok | {:error, term()}
  def validate(concept_metadata, nodes, effects, restricted) do
    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(fn {key, meta} ->
      check_concept(key, meta, {concept_metadata, nodes}, restricted)
    end)
    |> case do
      nil -> check_contributions(effects, granted_concepts(concept_metadata))
      error -> error
    end
  end

  defp check_concept({type, id}, meta, content, restricted) do
    path = "#{type}('#{id}').#{@grants_key}"

    case Map.fetch(meta, @grants_key) do
      :error ->
        nil

      {:ok, entries} ->
        cond do
          type in restricted.not_granting ->
            grants_error("#{path}: a concept of type #{inspect(type)} can't grant concepts")

          not is_list(entries) ->
            grants_error("#{path} must be a list of grants, got: #{inspect(entries)}")

          true ->
            entries
            |> Enum.with_index()
            |> Enum.find_value(&check_entry(path, &1, content, restricted))
        end
    end
  end

  defp check_entry(path, {entry, index}, {metadata, nodes}, restricted) do
    path = "#{path}[#{index}]"

    cond do
      not is_map(entry) ->
        grants_error(
          "#{path} must be a table like {type = ..., id = ...}, got: #{inspect(entry)}"
        )

      extra = Enum.find(Map.keys(entry), &(&1 not in @entry_keys)) ->
        grants_error("#{path} has #{inspect(extra)}; a grant takes only type, id and when")

      not (is_binary(entry["type"]) and is_binary(entry["id"])) ->
        grants_error("#{path} needs the granted concept's type and id as strings")

      not Map.has_key?(metadata, {entry["type"], entry["id"]}) ->
        grants_error("#{path} grants #{entry["type"]}('#{entry["id"]}'), which isn't defined")

      entry["type"] in restricted.not_grantable ->
        grants_error(
          "#{path} grants #{entry["type"]}('#{entry["id"]}'), but a concept of type " <>
            "#{inspect(entry["type"])} can't be granted"
        )

      true ->
        check_when(path, entry["when"], nodes)
    end
  end

  defp check_when(_path, nil, _nodes), do: nil

  defp check_when(path, formula, nodes) when is_binary(formula) do
    with {:ok, _ast} <- Expression.parse(formula),
         nil <- Enum.find(Expression.extract_refs(formula), &(not Map.has_key?(nodes, &1))) do
      nil
    else
      {:error, {:parse_error, message}} ->
        grants_error("#{path}.when: #{inspect(formula)} doesn't parse: #{message}")

      missing ->
        grants_error("#{path}.when reads #{ref(missing)}, which isn't a node")
    end
  end

  defp check_when(path, other, _nodes),
    do: grants_error("#{path}.when must be a formula string, got: #{inspect(other)}")

  defp check_contributions(effects, granted) do
    Enum.find_value(effects, :ok, fn
      %Effect{target: {type, id, @granted_field} = target, source: source} ->
        if MapSet.member?(granted, {type, id}) do
          {:error,
           {:granted_field_contribution,
            "#{source_ref(source)} contributes to #{ref(target)}, which reports whether " <>
              "the concept is granted; grant it with `#{@grants_key}` instead"}}
        end

      _ ->
        nil
    end)
  end

  defp grants_error(message), do: {:error, {:invalid_grants, message}}

  @doc """
  The dependency edges grants add to the graph, as `{from, to}` node keys.

  A concept a grant reaches (the granted concept, and every concept its
  choices could select, through their choices in turn) applies only while
  the grant holds, so each of its contributions, its choices'
  `contributes_value` and its own grants depends on the granted concept's
  `granted` node. Every grant's `granted` node depends on what its `when`
  reads. Which option a character picks isn't known here, so every option
  counts (every concept of the type, for a choice without `options`); a
  choice granting to the inventory selects items, which aren't active, and
  is left out. Only edges between `nodes` are given. Choice filters read
  each type's level field from `level_fields` (`RuleModule.level_fields/1`).
  """
  @spec edges(map(), map(), [Effect.t()], %{String.t() => String.t()}) ::
          [{Effect.node_key(), Effect.node_key()}]
  def edges(concept_metadata, nodes, effects, level_fields) do
    gates = static_gates(concept_metadata, level_fields)
    effects_by_source = Enum.group_by(effects, &source_key(&1.source))

    when_edges =
      for {_key, meta} <- concept_metadata,
          %{type: type, id: id, when: formula} <- grants(meta),
          is_binary(formula),
          ref <- Expression.extract_refs(formula),
          do: {ref, granted_key({type, id})}

    gate_edges =
      for {key, gate_nodes} <- gates,
          target <- dependent_targets(key, concept_metadata, effects_by_source),
          Map.has_key?(nodes, target),
          gate <- gate_nodes,
          do: {gate, target}

    Enum.uniq(when_edges ++ gate_edges)
  end

  # The granted nodes each concept a grant reaches depends on.
  defp static_gates(concept_metadata, level_fields) do
    concept_metadata
    |> granted_concepts()
    |> Enum.reduce(%{}, fn granted, acc ->
      gate = granted_key(granted)

      {concept_metadata, level_fields}
      |> reach([granted], %{})
      |> Enum.reduce(acc, fn key, acc -> Map.update(acc, key, [gate], &[gate | &1]) end)
    end)
  end

  # The concepts reached, as keys of `seen`: a map rather than a MapSet,
  # whose opaque type dialyzer loses across the recursion.
  defp reach(_content, [], seen), do: Map.keys(seen)

  # `content` is the concept metadata and the types' level fields.
  defp reach({metadata, level_fields} = content, [key | rest], seen) do
    if Map.has_key?(seen, key),
      do: reach(content, rest, seen),
      else:
        reach(
          content,
          Selections.choice_targets(metadata, key, level_fields) ++ rest,
          Map.put(seen, key, true)
        )
  end

  defp dependent_targets(key, concept_metadata, effects_by_source) do
    meta = Map.get(concept_metadata, key, %{})

    contributed = for %Effect{target: target} <- Map.get(effects_by_source, key, []), do: target
    granted = for grant <- grants(meta), do: granted_key({grant.type, grant.id})

    contributed ++ granted ++ choice_contribution_targets(meta, concept_metadata)
  end

  defp choice_contribution_targets(%{"choices" => choices}, concept_metadata)
       when is_map(choices) do
    for {_id, %{"contributes_field" => field, "type" => type} = choice_def} <- choices,
        option <- choice_option_ids(choice_def, concept_metadata),
        do: {type, option, field}
  end

  defp choice_contribution_targets(_meta, _concept_metadata), do: []

  defp choice_option_ids(%{"options" => options}, _metadata) when is_list(options), do: options

  defp choice_option_ids(%{"type" => type}, metadata),
    do: for({{^type, id}, _meta} <- metadata, do: id)

  defp source_key({type, id}), do: {type, id}
  defp source_key({type, id, _field}), do: {type, id}
  defp source_key(_source), do: nil

  defp ref({type, id, field}), do: "#{type}('#{id}').#{field}"

  defp source_ref({type, id}), do: "#{type}('#{id}')"
  defp source_ref(source), do: inspect(source)
end
