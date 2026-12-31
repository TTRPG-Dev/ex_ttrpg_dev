defmodule ExTTRPGDev.RuleSystem.Graph do
  @moduledoc """
  Builds and validates the dependency DAG for a rule system.

  Each node in the DAG is identified by a `{type_id, concept_id, field_name}` 3-tuple.
  Directed edges flow from dependency to dependent (e.g. `base_score` → `total_score`).

  ## Validation order

  `build/1` runs its checks in one chain and stops at the first error. Most
  checks are order-free: they read only what they validate, or read other
  metadata tolerantly, skipping what's malformed for its own check to
  report. The rest rely on an earlier check, either so they don't crash
  on malformed input or so a mistake is reported as itself rather than as
  a confusing error elsewhere. Those dependencies (module names are under
  `ExTTRPGDev.RuleSystem`):

  - `validate_choice_options` runs first. It guarantees every `choices` is
    a table of tables with defined types, options and tables, valid option
    gates and a number or formula `contributes_value`. Relying on it:
    `validate_multiclass_tables` (looks a class's choices up as a map),
    `ResourceRules.validate_contributions/2` (enumerates them) and
    `add_choice_contributes_edges` (enumerates them and their
    `contributes_value` formulas). Each would crash on a malformed table.
  - `FormulaRules.validate/4` guarantees every formula is a string that
    parses. `add_node_edges` relies on it: extracting a formula's
    references crashes on a non-string.
  - `TimeRules.validate/1` runs before the checks that read units by name
    (`ResourceRules.validate/3` for an event's `takes` and an action's
    `lasts`, `AppliedRules.validate_durations/2` for `lasts`), so a broken
    unit is reported as itself rather than as an undeclared unit (#277).
    `ActivationRules.validate/4` (an `on_refused`'s `lasts`) runs after it
    for the same reason.
  - `RollRules.validate/3` runs before `ResourceRules.validate/3`, which
    reads the roll a rolled outcome action makes, so a broken roll is
    reported as itself rather than as an error in the action (#347).
  - Within `validate_inventory_rules`,
    `InventoryRules.validate_required_fields/2` runs before
    `InventoryRules.validate_required_field_selections/3`, so a malformed
    `requires_field` is reported as such rather than inside a selection
    error that quotes it.
  - Before any of these, the loader has checked each appliable concept's
    `levels` (`AppliedRules.check_levels/3`), which
    `ResourceRules.validate/3` reads for an action's `applies` (and
    `ActivationRules.validate/4` for an `on_refused`'s), and the
    module's `level_node`, which `add_class_level_edges` reads.

  Order-free: `validate_inventory_rules`' other checks,
  `AppliedRules.validate_not_selected/2` and
  `AppliedRules.validate_contributions/2`, `TableRules.validate/1`,
  `GrantRules.validate/4`, `InstanceRules.validate/3`,
  `ProgressionRules.validate/1` and
  `PcAvailability.validate/3` (the selection checks read through
  `Selections`, which skips malformed choices, entries and decisions), and
  the graph steps `add_effect_edges` and `add_grant_edges` (each skips a
  value that isn't a formula string).

  A new check that reads something another check validates goes after it,
  and says so here.
  """

  alias ExTTRPGDev.RuleSystem.ActivationRules
  alias ExTTRPGDev.RuleSystem.AppliedRules
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.FormulaRules
  alias ExTTRPGDev.RuleSystem.GrantRules
  alias ExTTRPGDev.RuleSystem.InstanceRules
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystem.Node
  alias ExTTRPGDev.RuleSystem.OptionFilter
  alias ExTTRPGDev.RuleSystem.PcAvailability
  alias ExTTRPGDev.RuleSystem.ProgressionRules
  alias ExTTRPGDev.RuleSystem.ResourceRules
  alias ExTTRPGDev.RuleSystem.RollRules
  alias ExTTRPGDev.RuleSystem.RuleModule
  alias ExTTRPGDev.RuleSystem.TableRules
  alias ExTTRPGDev.RuleSystem.TimeRules
  alias ExTTRPGDev.RuleSystem.Vocabulary

  @table_type Vocabulary.table_type()
  @option_gate_key Vocabulary.option_available_when_key()

  @doc """
  Builds a validated DAG from loader output.

  Returns `{:ok, system_map}` where `system_map` contains:
  - `:graph` — the libgraph `Graph.t()`
  - `:nodes` — node registry from the loader
  - `:rolling_methods`, `:concept_metadata`, `:effects` — passed through

  Returns `{:error, reason}` if any references are undefined, or
  `{:error, {:cycle_detected, reason}}` if the graph contains cycles.
  """
  def build(loader_data) do
    %{nodes: nodes, effects: effects, concept_metadata: concept_metadata} = loader_data

    graph =
      nodes
      |> Map.keys()
      |> Enum.reduce(Graph.new(type: :directed), &Graph.add_vertex(&2, &1))

    # Order: see "Validation order" in the moduledoc. Each step's comment
    # names what it relies on; a step without one is order-free.
    # First: later steps enumerate `choices` and would crash on a bad one.
    with :ok <- validate_choice_options(concept_metadata, nodes, level_fields(loader_data)),
         # Before add_node_edges, which crashes on a formula that isn't a string.
         :ok <-
           FormulaRules.validate(
             nodes,
             effects,
             concept_metadata,
             Map.keys(item_fields(loader_data))
           ),
         :ok <- validate_inventory_rules(loader_data, nodes),
         # After validate_choice_options: looks the class's choices up as a map.
         :ok <- validate_multiclass_tables(nodes, concept_metadata, Map.get(loader_data, :module)),
         # Before the checks that read units, so a broken unit is reported as
         # itself rather than as an undeclared unit named by `lasts` or `takes`.
         :ok <- TimeRules.validate(concept_metadata),
         # Before ResourceRules, so a broken roll is reported as itself rather
         # than as an error in the rolled action that makes it.
         :ok <- RollRules.validate(concept_metadata, nodes, item_fields(loader_data)),
         # After TimeRules (takes, lasts) and RollRules (a rolled action's roll).
         :ok <-
           ResourceRules.validate(
             nodes,
             concept_metadata,
             AppliedRules.appliable_types(loader_data)
           ),
         # After TimeRules: an on_refused's lasts reads units by name.
         :ok <- validate_activation(loader_data, nodes),
         # After validate_choice_options: enumerates each concept's choices.
         :ok <- ResourceRules.validate_contributions(effects, concept_metadata),
         :ok <-
           AppliedRules.validate_not_selected(
             concept_metadata,
             AppliedRules.appliable_types(loader_data)
           ),
         :ok <-
           AppliedRules.validate_contributions(
             effects,
             AppliedRules.appliable_types(loader_data)
           ),
         # After TimeRules: reads `lasts` units by name.
         :ok <-
           AppliedRules.validate_durations(
             concept_metadata,
             AppliedRules.appliable_types(loader_data)
           ),
         :ok <- TableRules.validate(concept_metadata),
         :ok <-
           GrantRules.validate(concept_metadata, nodes, effects, grant_restrictions(loader_data)),
         :ok <- InstanceRules.validate(nodes, concept_metadata, class_type(loader_data)),
         :ok <- validate_pc_available(loader_data),
         :ok <- ProgressionRules.validate(concept_metadata),
         # After FormulaRules.
         {:ok, graph} <- add_node_edges(graph, nodes),
         {:ok, graph} <- add_effect_edges(graph, nodes, effects),
         # After validate_choice_options.
         {:ok, graph} <- add_choice_contributes_edges(graph, nodes, concept_metadata),
         {:ok, graph} <- add_class_level_edges(graph, nodes, Map.get(loader_data, :module)) do
      graph = add_grant_edges(graph, loader_data, nodes, effects)

      if Graph.is_acyclic?(graph) do
        {:ok,
         %{
           graph: graph,
           nodes: nodes,
           rolling_methods: loader_data.rolling_methods,
           concept_metadata: loader_data.concept_metadata,
           effects: loader_data.effects
         }}
      else
        {:error, {:cycle_detected, "The rule system contains circular dependencies"}}
      end
    end
  end

  defp class_type(loader_data) do
    case Map.get(loader_data, :module) do
      %RuleModule{class_concept_type: type} -> type
      _ -> nil
    end
  end

  # Reserved concepts are never active, and items are carried rather than
  # held, so neither grants. A reserved concept can't be granted either,
  # nor a class, whose levels come from the character's level record, nor
  # a concept that is the character's only by being applied. An item can
  # be: it's carried while the grant holds (Characters.GrantedItems).
  defp grant_restrictions(loader_data) do
    not_granting = Vocabulary.reserved_concept_types() ++ Map.keys(item_fields(loader_data))

    %{
      not_granting: not_granting,
      not_grantable:
        Vocabulary.reserved_concept_types() ++
          AppliedRules.appliable_types(loader_data) ++ List.wrap(class_type(loader_data))
    }
  end

  # See GrantRules.edges/4: what a granted concept brings depends on its
  # `granted` node, which depends on what the grant's `when` reads.
  defp add_grant_edges(graph, loader_data, nodes, effects) do
    loader_data.concept_metadata
    |> GrantRules.edges(nodes, effects, level_fields(loader_data))
    |> Enum.reduce(graph, fn {from, to}, g -> Graph.add_edge(g, from, to) end)
  end

  defp validate_pc_available(loader_data),
    do:
      PcAvailability.validate(
        loader_data.concept_metadata,
        building_types(loader_data),
        level_fields(loader_data)
      )

  defp level_fields(loader_data) do
    case Map.get(loader_data, :module) do
      %RuleModule{} = module -> RuleModule.level_fields(module)
      _ -> %{}
    end
  end

  defp building_types(loader_data) do
    case Map.get(loader_data, :module) do
      %RuleModule{character_building_choices: choices} -> Enum.map(choices, & &1.concept_type)
      _ -> []
    end
  end

  @doc "Returns nodes in topological evaluation order."
  def topological_order(%{graph: graph}) do
    Graph.topsort(graph)
  end

  # A class's multiclass table is only read at level-up and on pending
  # choices, so mistakes in it would otherwise surface long after loading.
  defp validate_multiclass_tables(nodes, concept_metadata, %RuleModule{class_concept_type: type})
       when is_binary(type) do
    multiclass_key = Vocabulary.multiclass_key()

    Enum.find_value(concept_metadata, :ok, fn
      {{^type, id}, %{^multiclass_key => table} = meta} ->
        check_multiclass_table("#{type}('#{id}').#{multiclass_key}", table, meta, nodes)

      _ ->
        nil
    end)
  end

  defp validate_multiclass_tables(_nodes, _concept_metadata, _module), do: :ok

  defp check_multiclass_table(path, table, meta, nodes) when is_map(table) do
    check_multiclass_prerequisite(path, table["prerequisite"], nodes) ||
      check_multiclass_choices(path, table["choices"], Map.get(meta, "choices", %{}))
  end

  defp check_multiclass_table(path, table, _meta, _nodes),
    do: {:error, {:invalid_multiclass_table, "#{path} must be a table, got: #{inspect(table)}"}}

  defp check_multiclass_prerequisite(_path, nil, _nodes), do: nil

  defp check_multiclass_prerequisite(path, expr, nodes) when is_binary(expr) do
    missing = Enum.find(Expression.extract_refs(expr), &(not Map.has_key?(nodes, &1)))

    case {Expression.parse(expr), missing} do
      {{:error, {:parse_error, message}}, _} ->
        {:error, {:invalid_multiclass_table, "#{path}.prerequisite: #{message}"}}

      {_, {type_id, concept_id, field}} ->
        {:error,
         {:undefined_ref,
          "#{type_id}('#{concept_id}').#{field} referenced but not defined " <>
            "(in #{path}.prerequisite)"}}

      _ ->
        nil
    end
  end

  defp check_multiclass_prerequisite(path, expr, _nodes) do
    {:error,
     {:invalid_multiclass_table,
      "#{path}.prerequisite must be a formula string, got: #{inspect(expr)}"}}
  end

  defp check_multiclass_choices(_path, nil, _choices), do: nil

  defp check_multiclass_choices(path, ids, choices) when is_list(ids) do
    case Enum.find(ids, &(not Map.has_key?(choices, &1))) do
      nil ->
        nil

      missing ->
        {:error,
         {:invalid_multiclass_table,
          "#{path}.choices names #{inspect(missing)}, which isn't one of the class's choices"}}
    end
  end

  defp check_multiclass_choices(path, ids, _choices) do
    {:error,
     {:invalid_multiclass_table,
      "#{path}.choices must be a list of choice IDs, got: #{inspect(ids)}"}}
  end

  # A class's level is contributed by the character's level record, through
  # effects conditioned on the total level (see Characters.Effects). Those
  # effects aren't known at load time, so the dependency on the level node
  # is added here for every class level node.
  defp add_class_level_edges(graph, nodes, %RuleModule{class_concept_type: class_type} = module)
       when is_binary(class_type) do
    level_field = Vocabulary.class_level_field()

    nodes
    |> Map.keys()
    |> Enum.filter(&match?({^class_type, _id, ^level_field}, &1))
    |> Enum.reduce_while({:ok, graph}, fn level_key, {:ok, g} ->
      case validate_and_add_refs(g, nodes, module.level_node, level_key) do
        {:ok, g} -> {:cont, {:ok, g}}
        error -> {:halt, error}
      end
    end)
  end

  defp add_class_level_edges(graph, _nodes, _module), do: {:ok, graph}

  defp add_choice_contributes_edges(graph, nodes, concept_metadata) do
    choices =
      for {_key, meta} <- concept_metadata,
          {_choice_id, %{"contributes_value" => _} = choice_def} <-
            Map.get(meta, "choices", %{}),
          do: choice_def

    Enum.reduce_while(choices, {:ok, graph}, fn choice_def, {:ok, g} ->
      case add_contributes_choice_edges(g, nodes, choice_def) do
        {:ok, g} -> {:cont, {:ok, g}}
        error -> {:halt, error}
      end
    end)
  end

  defp add_contributes_choice_edges(graph, _nodes, %{"options" => nil}), do: {:ok, graph}

  defp add_contributes_choice_edges(graph, nodes, choice_def) do
    case choice_def do
      %{
        "contributes_field" => field,
        "contributes_value" => value,
        "type" => target_type,
        "options" => options
      } ->
        Enum.reduce_while(options, {:ok, graph}, fn option_id, {:ok, g} ->
          add_contributes_option_edge(g, nodes, {target_type, option_id, field}, value)
        end)

      _ ->
        {:ok, graph}
    end
  end

  defp add_contributes_option_edge(graph, nodes, target_key, value) do
    if Map.has_key?(nodes, target_key) do
      # Only a formula string has refs to add; a numeric value is a constant
      # with no dependencies, same as a numeric `contributes` effect value.
      case add_formula_effect_edge(graph, nodes, target_key, value) do
        {:ok, g} -> {:cont, {:ok, g}}
        error -> {:halt, error}
      end
    else
      {:cont, {:ok, graph}}
    end
  end

  defp validate_choice_options(concept_metadata, nodes, level_fields) do
    valid_type_ids =
      concept_metadata
      |> Map.keys()
      |> MapSet.new(fn {type_id, _} -> type_id end)

    error =
      Enum.find_value(concept_metadata, fn {concept_key, meta} ->
        check_concept_choices(
          concept_key,
          Map.get(meta, "choices", %{}),
          valid_type_ids,
          {concept_metadata, nodes, level_fields}
        )
      end)

    if error, do: error, else: :ok
  end

  # `choices` must be a table of choice tables. Anything else (e.g.
  # `choices = ["a"]`) has no choice definitions to read and would crash
  # every later reader of it.
  defp check_concept_choices({type_id, concept_id}, choices, _valid_type_ids, _content)
       when not is_map(choices) do
    {:error,
     {:invalid_choices,
      "#{type_id}('#{concept_id}').choices must be a table of choice definitions, got: " <>
        inspect(choices)}}
  end

  defp check_concept_choices(
         {type_id, concept_id},
         choices,
         valid_type_ids,
         {concept_metadata, nodes, level_fields}
       ) do
    Enum.find_value(choices, fn {choice_id, choice_def} ->
      choice_path = {type_id, concept_id, choice_id}

      cond do
        not is_map(choice_def) ->
          {:error,
           {:invalid_choices,
            "#{type_id}('#{concept_id}').choices.#{choice_id} must be a table, got: " <>
              inspect(choice_def)}}

        choice_def["type"] == @table_type ->
          check_table_choice(choice_path, choice_def, {concept_metadata, level_fields})

        true ->
          check_concept_choice(choice_path, choice_def, valid_type_ids, {concept_metadata, nodes})
      end
    end)
  end

  # The first error of a choice that isn't a table choice, or nil.
  defp check_concept_choice(choice_path, choice_def, valid_type_ids, {concept_metadata, nodes}) do
    [
      fn -> check_choice(choice_path, choice_def, valid_type_ids, concept_metadata) end,
      fn -> check_contributes_value(choice_path, choice_def) end,
      fn -> check_option_gate(choice_path, choice_def, concept_metadata, nodes) end
    ]
    |> Enum.find_value(& &1.())
  end

  # A choice answered from a table records an entry's text or concept, not
  # an option, so the keys that shape option lists and what a selection
  # grants mean nothing on it.
  @table_choice_excluded_keys ~w(options grants_to contributes_field contributes_value) ++
                                [@option_gate_key]

  # `offered` is the concept metadata and the types' level fields.
  defp check_table_choice(
         {type_id, concept_id, choice_id},
         choice_def,
         {concept_metadata, _level_fields} = offered
       ) do
    path = "#{type_id}('#{concept_id}').choices.#{choice_id}"
    table_id = choice_def["table"]

    cond do
      not is_binary(table_id) ->
        {:error,
         {:invalid_table_choice, "#{path} needs the table to roll on, e.g. table = \"bonds\""}}

      not Map.has_key?(concept_metadata, {@table_type, table_id}) ->
        {:error,
         {:invalid_table_choice, "#{path} names table #{inspect(table_id)}, which isn't defined"}}

      key = Enum.find(@table_choice_excluded_keys, &Map.has_key?(choice_def, &1)) ->
        {:error,
         {:invalid_table_choice, "#{path} rolls on a table, so it can't have #{inspect(key)}"}}

      not is_boolean(Map.get(choice_def, "allow_custom_text", false)) ->
        {:error,
         {:invalid_table_choice,
          "#{path}.allow_custom_text must be true or false, got: " <>
            inspect(choice_def["allow_custom_text"])}}

      true ->
        check_table_cycle(path, table_id, {type_id, concept_id}, offered)
    end
  end

  # A table entry that leads back to the concept rolling on it would let a
  # concept select itself, making a character's choices endless.
  defp check_table_cycle(path, table_id, scope, {concept_metadata, level_fields}) do
    case TableRules.entry_leading_back(concept_metadata, table_id, scope, level_fields) do
      nil ->
        nil

      {entry_type, entry_id} ->
        {scope_type, scope_id} = scope

        {:error,
         {:invalid_table_choice,
          "#{path} rolls on table #{inspect(table_id)}, whose entry " <>
            "#{entry_type}('#{entry_id}') leads back to #{scope_type}('#{scope_id}'); " <>
            "a table can't grant the concept that rolls on it"}}
    end
  end

  defp check_choice(
         {type_id, concept_id, choice_id},
         choice_def,
         valid_type_ids,
         concept_metadata
       ) do
    choice_type = choice_def["type"]
    options = choice_def["options"] || []

    if MapSet.member?(valid_type_ids, choice_type) do
      missing = Enum.find(options, &(not Map.has_key?(concept_metadata, {choice_type, &1})))

      if missing do
        {:error,
         {:undefined_choice_option,
          "#{type_id}('#{concept_id}').choices.#{choice_id} option \"#{missing}\" not found in type \"#{choice_type}\""}}
      else
        check_choice_filter("#{type_id}('#{concept_id}').choices.#{choice_id}", choice_def)
      end
    else
      {:error,
       {:undefined_choice_type,
        "#{type_id}('#{concept_id}').choices.#{choice_id} references undefined type \"#{choice_type}\""}}
    end
  end

  defp check_choice_filter(path, choice_def) do
    case OptionFilter.check_choice_filter(path <> ".filter", choice_def["filter"]) do
      nil -> nil
      message -> {:error, {:invalid_choice_filter, message}}
    end
  end

  # A number is contributed as-is and a string is evaluated as a formula;
  # anything else (a TOML bool, array, table, date) has no meaning as a
  # contribution and would otherwise crash edge building or evaluation.
  defp check_contributes_value(_choice_path, %{"contributes_value" => value})
       when is_number(value) or is_binary(value),
       do: nil

  defp check_contributes_value({type_id, concept_id, choice_id}, %{"contributes_value" => value}) do
    {:error,
     {:invalid_contributes_value,
      "#{type_id}('#{concept_id}').choices.#{choice_id} contributes_value must be a number " <>
        "or a formula string, got: #{inspect(value)}"}}
  end

  defp check_contributes_value(_choice_path, _choice_def), do: nil

  # The gate is checked once per option it will be evaluated for, bound as
  # it will be then: a reference that exists for one option may not exist
  # for another (a field only some skills have).
  defp check_option_gate(
         choice_path,
         %{@option_gate_key => formula} = choice_def,
         metadata,
         nodes
       )
       when is_binary(formula) do
    metadata
    |> gated_option_ids(choice_def)
    |> Enum.find_value(&check_bound_gate(choice_path, formula, &1, nodes))
  end

  defp check_option_gate(choice_path, %{@option_gate_key => value}, _metadata, _nodes),
    do: option_gate_error(choice_path, "must be a formula string, got: #{inspect(value)}")

  defp check_option_gate(_choice_path, _choice_def, _metadata, _nodes), do: nil

  # The options the gate can be evaluated for, as Characters.SubChoices
  # lists them (a table choice can't have a gate: see
  # @table_choice_excluded_keys). Listed here rather than called, so the
  # rule system doesn't depend on the character layer.
  defp gated_option_ids(_metadata, %{"options" => options}) when is_list(options), do: options

  defp gated_option_ids(metadata, %{"type" => type}) do
    for {{^type, id}, _meta} <- metadata, do: id
  end

  defp check_bound_gate(choice_path, formula, option, nodes) do
    bound = Expression.bind_concept(formula, Vocabulary.option_variable(), option)

    case Expression.parse(bound) do
      {:ok, _ast} ->
        case Enum.find(Expression.extract_refs(bound), &(not Map.has_key?(nodes, &1))) do
          nil ->
            nil

          {type_id, concept_id, field} ->
            option_gate_error(
              choice_path,
              "reads #{type_id}('#{concept_id}').#{field} for option #{inspect(option)}, " <>
                "which isn't a node"
            )
        end

      {:error, {:parse_error, message}} ->
        option_gate_error(choice_path, "#{inspect(formula)} doesn't parse: #{message}")
    end
  end

  defp option_gate_error({type_id, concept_id, choice_id}, message) do
    {:error,
     {:invalid_option_available_when,
      "#{type_id}('#{concept_id}').choices.#{choice_id}.#{@option_gate_key} #{message}"}}
  end

  defp validate_inventory_rules(loader_data, nodes) do
    rules = Map.get(loader_data, :inventory_rules) || %InventoryRules{}

    metadata = loader_data.concept_metadata

    with :ok <- InventoryRules.validate(rules, nodes),
         # Before validate_required_field_selections, so a malformed
         # requires_field is reported as itself.
         :ok <- InventoryRules.validate_required_fields(rules, metadata),
         :ok <-
           InventoryRules.validate_required_field_selections(
             metadata,
             building_types(loader_data),
             level_fields(loader_data)
           ),
         do: InventoryRules.validate_starting_equipment(rules, metadata)
  end

  defp validate_activation(loader_data, nodes),
    do:
      ActivationRules.validate(
        Map.get(loader_data, :inventory_rules) || %InventoryRules{},
        loader_data.concept_metadata,
        nodes,
        AppliedRules.appliable_types(loader_data)
      )

  # Each inventory type's item field names, for gates reading item.<field>.
  defp item_fields(%{inventory_rules: %InventoryRules{types: types}}),
    do: Map.new(types, fn {type, config} -> {type, Map.keys(config.schema)} end)

  defp item_fields(_loader_data), do: %{}

  defp add_node_edges(graph, nodes) do
    Enum.reduce_while(nodes, {:ok, graph}, fn {node_key, node}, {:ok, g} ->
      add_node_edge(g, nodes, node_key, node_formula(node))
    end)
  end

  defp add_node_edge(graph, _nodes, node_key, :resource_current) do
    {max_key, used_key} = ResourceRules.current_inputs(node_key)

    {:cont,
     {:ok, graph |> Graph.add_edge(max_key, node_key) |> Graph.add_edge(used_key, node_key)}}
  end

  defp add_node_edge(graph, _nodes, _node_key, nil), do: {:cont, {:ok, graph}}

  defp add_node_edge(graph, nodes, node_key, formula) do
    case validate_and_add_refs(graph, nodes, formula, node_key) do
      {:ok, new_g} -> {:cont, {:ok, new_g}}
      error -> {:halt, error}
    end
  end

  defp node_formula(%Node{type: :formula, formula: formula}), do: formula
  defp node_formula(%Node{type: :accumulator, base: base}), do: base
  defp node_formula(%Node{type: :mapping, input: input}), do: input
  defp node_formula(%Node{type: :resource_current}), do: :resource_current
  defp node_formula(_), do: nil

  defp add_effect_edges(graph, nodes, effects) do
    Enum.reduce_while(effects, {:ok, graph}, fn effect, {:ok, g} ->
      case add_single_effect_edge(g, nodes, effect) do
        {:ok, new_g} -> {:cont, {:ok, new_g}}
        error -> {:halt, error}
      end
    end)
  end

  defp add_single_effect_edge(graph, nodes, %Effect{target: target_key} = effect)
       when is_tuple(target_key) do
    if Map.has_key?(nodes, target_key) do
      # `when` is evaluated alongside `value` while resolving the target, so
      # the nodes it reads are dependencies of the target just the same.
      with {:ok, graph} <- add_formula_effect_edge(graph, nodes, target_key, effect.value) do
        add_formula_effect_edge(graph, nodes, target_key, effect.when)
      end
    else
      {:error, {:undefined_effect_target, target_key}}
    end
  end

  # The Loader only emits tuple targets (unparseable ones are warned about
  # and dropped at load time), so anything else reaching this point is a
  # caller bug worth rejecting rather than silently ignoring.
  defp add_single_effect_edge(_graph, _nodes, %Effect{target: target}) do
    {:error, {:invalid_effect_target, target}}
  end

  defp add_formula_effect_edge(graph, nodes, target_key, value) when is_binary(value) do
    validate_and_add_refs(graph, nodes, value, target_key)
  end

  defp add_formula_effect_edge(graph, _nodes, _target_key, _value), do: {:ok, graph}

  defp validate_and_add_refs(graph, nodes, formula, dependent_key) do
    refs = Expression.extract_refs(formula)

    missing =
      Enum.find(refs, fn ref_key ->
        not Map.has_key?(nodes, ref_key)
      end)

    case missing do
      {type_id, concept_id, field_name} ->
        {:error,
         {:undefined_ref,
          "#{type_id}('#{concept_id}').#{field_name} referenced but not defined " <>
            "(depended on by #{inspect(dependent_key)})"}}

      nil ->
        new_graph =
          Enum.reduce(refs, graph, fn ref_key, g ->
            Graph.add_edge(g, ref_key, dependent_key)
          end)

        {:ok, new_graph}
    end
  end
end
