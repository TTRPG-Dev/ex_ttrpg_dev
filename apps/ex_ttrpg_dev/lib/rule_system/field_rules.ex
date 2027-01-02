defmodule ExTTRPGDev.RuleSystem.FieldRules do
  @moduledoc """
  Reads a system's field schemas and checks concept metadata against them
  (see "Field schemas" below).

  `parse_schemas/2` runs when the system is loaded, and `check/2` once its
  concepts are read. The parsed fields are each concept type's `fields`
  (`ExTTRPGDev.RuleSystem.RuleModule.ConceptType`), as
  `ExTTRPGDev.RuleSystem.Field` structs.

  ## Field schemas

  A concept type declares the fields its concepts carry in its own file,
  `schemas/<type_id>.toml` next to `module.toml`: the metadata a form would
  ask for (a weapon's damage, a spell's school). Each entry under
  `fields` names a metadata key and says what it holds:

  ```toml
  # schemas/equipment.toml
  [fields.category]
  type = "enum"
  values = ["weapon", "armor", "adventuring_gear", "tool", "trade_good"]
  required = true
  label = "Category"

  [fields.weight]
  type = "number"
  min = 0

  [fields.damages]
  type = "list"
  of = {type = "table", fields = {dice = {type = "dice", required = true}, type = {type = "concept", concept_type = "damage_type", required = true}}}
  ```

  Keys of a field:

  - `"type"` *(string, required)* — one of:
    - `"string"`, `"boolean"`.
    - `"integer"`, `"number"` (an integer or a float), with optional
      `"min"` and `"max"` bounds, inclusive.
    - `"dice"` — dice notation, as `ExTTRPGDev.RuleSystem.Dice.parse/1`
      reads it (`"2d6+3"`, `"d8"`), or a whole number, as an integer or a
      string: a flat amount, which a roll's `dice_field` reads as one too
      (the SRD blowgun's `"1"` piercing damage).
    - `"enum"` — a string from `"values"` *(non-empty list of strings,
      required)*.
    - `"concept"` — the ID of a concept of `"concept_type"` *(string,
      required: a declared concept type other than `"rolling_method"`)*.
      The concept must exist.
    - `"list"` — a list whose elements are each an `"of"` *(field,
      required)*: a field without `"required"` or `"label"`, which mean
      nothing for an element.
    - `"table"` — a table whose keys are its `"fields"` *(table of
      fields, required)*. A key it doesn't declare is refused, as on a
      concept.
  - `"required"` *(boolean, optional, default `false`)* — every concept
    of the type (or every table, for a table's field) must set it.
  - `"label"` *(string, optional)* — a display name.

  What a schema doesn't cover:

  - The library's structural keys (`name`, `hidden`, `pc_available`,
    `contributes`, `choices`, `levels` and the rest listed in
    `ExTTRPGDev.RuleSystem.Loader`). The library reads and checks those
    itself, so a schema can't declare a field of the same name.
  - Node fields (a table with a `type` of `generated`, `accumulator`,
    `formula` or `mapping`): mechanics, not data. A field the schema
    declares is always read as data, even a table with a `type` or
    `formula` key of its own, so it can't also be a node; a schema field
    of the same name as a node the library adds to the type's concepts
    fails the load.
  - Rolling methods, whose keys are fixed: a `schemas/rolling_method.toml`
    fails the load. They aren't concepts a `concept` field can name
    either: its `concept_type` can't be `"rolling_method"`.

  A concept setting a metadata key that is neither a structural key nor a
  field of its type fails the load. A type without a schema file has no
  fields, so its concepts may set structural keys only.

  Some structural keys are read only on some concepts, and fail the load
  anywhere else, where they would silently do nothing:

  - a resource's, resource action's, event's, roll's, table's, time
    unit's or progression's own keys (`max`, `during`, `takes`,
    `crit_range`, `entries`, `equals`, `source`, ...) on a concept of
    another type;
  - `multiclass` on a concept not of the `class_concept_type`;
  - `levels`, `ends_on`, `reduced_on` and `lasts` on a concept not of an
    `appliable_concept_types` type;
  - `decisions` on a concept without `fixed_values`.

  A class's `multiclass` table (see "Class levels" in
  `ExTTRPGDev.RuleSystem.Loader`) may also hold the class's granted
  lists, read in place of the class's own: the keys a character list
  collects or a metadata contribution expands from the class type
  (`ExTTRPGDev.RuleSystem.RuleModule.granted_keys/2`). Each must be a
  field of the class type's schema, holding what the field holds. Any
  other key fails the load, since nothing reads it there (a
  `hit_die` in the table is never the additional class's).

  There are no conditional requirements (a
  `weapon_category` required only when `category` is `"weapon"`): they
  would need an expression language over metadata, and a form can offer
  every optional field instead. Adding them later wouldn't break a schema.

  ## Fields named by config

  Config that reads a metadata field names one a schema declares (or a
  structural key), or the load fails with `{:unknown_field_reference,
  messages}`:

  - a `[[character_list]]`'s `metadata_key`, and an inventory
    preparation's `mode_field`, `pool_field`, `always_prepared`
    `metadata_key` and `auto_activate_when` `class_field`: a field of
    any type, since the concepts they read can be of any type;
  - a `[[metadata_contributions]]` entry's `from_field`: a field of its
    `from_type`; each of its `label_filters`' `filter_field`: a field of
    its `to_type`;
  - a `[[concept_type]]`'s `level_field`, and an inventory preparation's
    `level_field`: an `integer` field of the type (the inventory type); a
    preparation with `max_level_field` must have one, named or its
    type's;
  - an inventory preparation pool's `class_filter_field`: a field of the
    inventory type;
  - a roll's `dice_field`: a field of its `target_type`, or a node of
    one of its concepts;
  - a choice's or progression's `filter.field_includes` `field`, and a
    progression's `filter.active_in` `field`: a `list` field of the type
    offered, since a filter matches nothing else;
  - a choice's or progression's `filter.level`, and a progression's
    `filter.min_level` and `filter.max_level_node`, read the offered
    type's `level_field`. A type naming none has every concept at level 0,
    so a `level` other than 0 or a `min_level` above 0 matches nothing
    and fails the load.

  ## Errors

  Every mistake is reported, not only the first. A schema that can't be
  read fails the load with `{:invalid_schema, messages}`:

  ```
  schemas/equipment.toml: field "weight": unknown type "num" (expected one of: string, integer, ...)
  schemas/equipment.toml: field "level" is a structural key, which the library reads itself
  ```

  Concepts that don't match their type's schema fail it with
  `{:invalid_metadata, messages}`, each naming the concept, the field and
  what was expected:

  ```
  equipment.naveket: field "weapon_category" is "exotic", expected one of: simple, martial
  equipment.naveket: field "damages"[0].type names damage_type "slashy", which isn't declared
  equipment.naveket: unknown field "rarty" (equipment declares: category, cost, damages, rarity)
  equipment.naveket: missing required field "category"
  ```
  """

  alias ExTTRPGDev.RuleSystem.{
    AppliedRules,
    Dice,
    Field,
    InstanceRules,
    InventoryRules,
    RuleModule,
    Selections,
    Vocabulary
  }

  alias ExTTRPGDev.RuleSystem.Selections.Selection

  # Bound at compile time, as in the Loader: see the comment there on
  # dialyzer and cross-module MapSets.
  @structural_keys MapSet.new(Vocabulary.structural_metadata_keys())
  @rolling_method_type Vocabulary.rolling_method_type()
  @multiclass_key Vocabulary.multiclass_key()
  @roll_type Vocabulary.roll_type()
  # max_level_node is a cap, which level 0 always passes.
  @level_filter_keys ~w(level min_level)
  # Reserved for the class-level and applied-level nodes; a concept's own
  # level is its type's level_field.
  @level_key "level"
  @hidden_key "hidden"

  @types ~w(string integer number boolean dice enum concept list table)
  @type_keys %{
    "integer" => ~w(min max),
    "number" => ~w(min max),
    "enum" => ~w(values),
    "concept" => ~w(concept_type),
    "list" => ~w(of),
    "table" => ~w(fields)
  }

  @typedoc "A concept type's fields, by name."
  @type fields :: %{String.t() => Field.t()}

  @typedoc """
  The data the loader builds (`ExTTRPGDev.RuleSystem.Loader`), of which
  only the nodes and concept metadata are read.
  """
  @type data :: %{
          required(:nodes) => map(),
          required(:concept_metadata) => map(),
          optional(atom()) => term()
        }

  @doc """
  Parses every schema of a source (`schemas/<type_id>.toml`, decoded, by
  type ID) for a system declaring the concept types `declared`. Returns
  `{:ok, %{type_id => fields}}`, or `{:error, {:invalid_schema, messages}}`
  with every mistake found.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.FieldRules.parse_schemas(
      ...>   %{"spell" => %{"fields" => %{"school" => %{"type" => "string", "required" => true}}}},
      ...>   MapSet.new(["spell"])
      ...> )
      {:ok, %{"spell" => %{"school" => %ExTTRPGDev.RuleSystem.Field{type: :string, required: true}}}}

      iex> ExTTRPGDev.RuleSystem.FieldRules.parse_schemas(
      ...>   %{"spell" => %{"fields" => %{"school" => %{"type" => "text"}}}},
      ...>   MapSet.new(["spell"])
      ...> )
      {:error, {:invalid_schema, [~s|schemas/spell.toml: field "school": unknown type "text" (expected one of: string, integer, number, boolean, dice, enum, concept, list, table)|]}}

  """
  @spec parse_schemas(%{String.t() => map()}, MapSet.t()) ::
          {:ok, %{String.t() => fields()}} | {:error, {:invalid_schema, [String.t()]}}
  def parse_schemas(schemas, declared) do
    results = schemas |> Enum.sort() |> Enum.map(&parse_schema(&1, declared))

    case Enum.flat_map(results, &schema_errors/1) do
      [] -> {:ok, Map.new(results, fn {:ok, type_id, fields} -> {type_id, fields} end)}
      errors -> {:error, {:invalid_schema, errors}}
    end
  end

  defp schema_errors({:ok, _type_id, _fields}), do: []
  defp schema_errors({:error, errors}), do: errors

  defp parse_schema({type_id, schema}, declared) do
    file = "schemas/#{type_id}.toml"

    cond do
      not MapSet.member?(declared, type_id) ->
        {:error, ["#{file}: no concept type #{inspect(type_id)} is declared in module.toml"]}

      type_id == @rolling_method_type ->
        {:error, ["#{file}: rolling methods have fixed keys, so they take no schema"]}

      true ->
        parse_schema_fields(file, type_id, schema, declared)
    end
  end

  defp parse_schema_fields(file, type_id, schema, declared) do
    unknown =
      for key <- schema |> Map.keys() |> Enum.sort(),
          key != "fields",
          do: "#{file}: unknown key #{inspect(key)} (a schema takes: fields)"

    {fields, errors} = parse_top_fields(file, Map.get(schema, "fields", %{}), declared)

    case unknown ++ errors do
      [] -> {:ok, type_id, fields}
      all -> {:error, all}
    end
  end

  defp parse_top_fields(file, specs, declared) when is_map(specs) do
    collect_fields(specs, fn name, spec ->
      path = "#{file}: field #{inspect(name)}"

      if MapSet.member?(@structural_keys, name),
        do: {:error, ["#{path} is a structural key, which the library reads itself"]},
        else: parse_field(spec, path, declared, false)
    end)
  end

  defp parse_top_fields(file, other, _declared),
    do: {%{}, ["#{file}: fields must be a table, got: #{inspect(other)}"]}

  # `element?` is true for a list's `of`, which can't be required or
  # labelled: those belong to the list.
  defp parse_field(%{"type" => type} = spec, path, declared, element?) when type in @types do
    allowed = allowed_keys(type, element?)

    unknown =
      for key <- spec |> Map.keys() |> Enum.sort(),
          key not in allowed,
          do:
            "#{path}: unknown key #{inspect(key)} (a #{type} field takes: #{Enum.join(allowed, ", ")})"

    {field, errors} = build_field(type, spec, path, declared)

    case unknown ++ common_errors(spec, path) ++ errors do
      [] -> {:ok, field}
      all -> {:error, all}
    end
  end

  defp parse_field(%{"type" => type}, path, _declared, _element?) do
    {:error,
     ["#{path}: unknown type #{inspect(type)} (expected one of: #{Enum.join(@types, ", ")})"]}
  end

  defp parse_field(spec, path, _declared, _element?) when is_map(spec),
    do: {:error, ["#{path}: missing required key \"type\""]}

  defp parse_field(spec, path, _declared, _element?),
    do: {:error, ["#{path}: expected a table, got: #{inspect(spec)}"]}

  defp allowed_keys(type, true), do: ["type" | Map.get(@type_keys, type, [])]
  defp allowed_keys(type, false), do: ~w(type required label) ++ Map.get(@type_keys, type, [])

  defp common_errors(spec, path) do
    required =
      case Map.get(spec, "required", false) do
        flag when is_boolean(flag) -> []
        other -> ["#{path}: required must be true or false, got: #{inspect(other)}"]
      end

    label =
      case Map.get(spec, "label") do
        label when is_binary(label) or is_nil(label) -> []
        other -> ["#{path}: label must be a string, got: #{inspect(other)}"]
      end

    required ++ label
  end

  defp build_field(type, spec, path, declared) do
    field = %Field{
      type: String.to_existing_atom(type),
      required: Map.get(spec, "required", false) == true,
      label: if(is_binary(spec["label"]), do: spec["label"])
    }

    build_typed(field, spec, path, declared)
  end

  defp build_typed(%Field{type: type} = field, spec, path, _declared)
       when type in [:integer, :number] do
    bound? = if type == :integer, do: &is_integer/1, else: &is_number/1
    noun = if type == :integer, do: "an integer", else: "a number"

    errors =
      for key <- ~w(min max),
          value = spec[key],
          value != nil and not bound?.(value),
          do: "#{path}: #{key} must be #{noun}, got: #{inspect(value)}"

    errors =
      if errors == [] and is_number(spec["min"]) and is_number(spec["max"]) and
           spec["min"] > spec["max"],
         do: ["#{path}: min #{spec["min"]} is greater than max #{spec["max"]}"],
         else: errors

    {%{field | min: spec["min"], max: spec["max"]}, errors}
  end

  defp build_typed(%Field{type: :enum} = field, spec, path, _declared) do
    case spec["values"] do
      [_ | _] = values ->
        if Enum.all?(values, &is_binary/1) and Enum.uniq(values) == values,
          do: {%{field | values: values}, []},
          else: {field, ["#{path}: values must be distinct strings, got: #{inspect(values)}"]}

      nil ->
        {field, ["#{path}: missing required key \"values\""]}

      other ->
        {field, ["#{path}: values must be a non-empty list of strings, got: #{inspect(other)}"]}
    end
  end

  defp build_typed(%Field{type: :concept} = field, spec, path, declared) do
    case spec["concept_type"] do
      nil ->
        {field, ["#{path}: missing required key \"concept_type\""]}

      @rolling_method_type ->
        {field,
         [
           "#{path}: concept_type can't be #{inspect(@rolling_method_type)}: rolling methods aren't concepts a field can name"
         ]}

      type_id when is_binary(type_id) ->
        if MapSet.member?(declared, type_id),
          do: {%{field | concept_type: type_id}, []},
          else: {field, ["#{path}: concept_type #{inspect(type_id)} isn't a declared type"]}

      other ->
        {field, ["#{path}: concept_type must be a string, got: #{inspect(other)}"]}
    end
  end

  defp build_typed(%Field{type: :list} = field, spec, path, declared) do
    case spec["of"] do
      nil ->
        {field, ["#{path}: missing required key \"of\""]}

      of ->
        case parse_field(of, "#{path}.of", declared, true) do
          {:ok, element} -> {%{field | of: element}, []}
          {:error, errors} -> {field, errors}
        end
    end
  end

  defp build_typed(%Field{type: :table} = field, spec, path, declared) do
    case spec["fields"] do
      specs when is_map(specs) and map_size(specs) > 0 ->
        {fields, errors} = parse_table_fields(specs, path, declared)
        {%{field | fields: fields}, errors}

      nil ->
        {field, ["#{path}: missing required key \"fields\""]}

      other ->
        {field, ["#{path}: fields must be a non-empty table, got: #{inspect(other)}"]}
    end
  end

  defp build_typed(field, _spec, _path, _declared), do: {field, []}

  defp parse_table_fields(specs, path, declared) do
    collect_fields(specs, &parse_field(&2, "#{path}.fields.#{&1}", declared, false))
  end

  # Parses each of `specs` with `parse_fun` (name, spec), returning the
  # fields that parsed and every error, in name order.
  defp collect_fields(specs, parse_fun) do
    specs
    |> Enum.sort()
    |> Enum.reduce({%{}, []}, fn {name, spec}, {fields, errors} ->
      case parse_fun.(name, spec) do
        {:ok, field} -> {Map.put(fields, name, field), errors}
        {:error, field_errors} -> {fields, errors ++ field_errors}
      end
    end)
  end

  @doc """
  Checks a loaded system's concepts against its concept types' schemas
  (`ExTTRPGDev.RuleSystem.RuleModule.ConceptType`'s `fields`) and where
  its structural keys may be. Returns `:ok`, `{:error, {:invalid_schema,
  messages}}` when a schema field shares its name with a node, or
  `{:error, {:invalid_metadata, messages}}` with every mistake in the
  concepts' metadata.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.{Field, FieldRules, RuleModule}
      iex> school = %Field{type: :enum, values: ["evocation"], required: true}
      iex> spell = %RuleModule.ConceptType{id: "spell", fields: %{"school" => school}}
      iex> rule_module = %RuleModule{concept_types: [spell]}
      iex> data = %{nodes: %{}, concept_metadata: %{{"spell", "light"} => %{"school" => "evocation"}}}
      iex> FieldRules.check(data, rule_module)
      :ok
      iex> data = %{nodes: %{}, concept_metadata: %{{"spell", "light"} => %{"colour" => 3, "max" => 1}}}
      iex> FieldRules.check(data, rule_module)
      {:error, {:invalid_metadata, [
        ~s|spell.light: unknown field "colour" (spell declares: school)|,
        ~s|spell.light: "max" is read only on resource concepts|,
        ~s|spell.light: missing required field "school"|
      ]}}

  """
  @spec check(data(), RuleModule.t()) ::
          :ok | {:error, {:invalid_schema | :invalid_metadata, [String.t()]}}
  def check(%{nodes: nodes, concept_metadata: concept_metadata}, %RuleModule{} = rule_module) do
    fields_by_type = RuleModule.fields_by_type(rule_module)

    with :ok <- check_node_collisions(nodes, fields_by_type) do
      case validate_metadata(concept_metadata, fields_by_type, placement(rule_module)) do
        [] -> :ok
        errors -> {:error, {:invalid_metadata, errors}}
      end
    end
  end

  @doc """
  Checks that every field module and inventory config names (see "Fields
  named by config") is declared. Returns `:ok`, or `{:error,
  {:unknown_field_reference, messages}}` with every one that isn't.
  """
  @spec check_references(
          data(),
          RuleModule.t(),
          InventoryRules.t()
        ) ::
          :ok | {:error, {:unknown_field_reference, [String.t()]}}
  def check_references(data, %RuleModule{} = rule_module, %InventoryRules{} = inventory_rules) do
    fields_by_type = RuleModule.fields_by_type(rule_module)
    declared? = &declared?(fields_by_type, &1, &2)

    errors =
      character_list_errors(rule_module, declared?) ++
        contribution_errors(rule_module, declared?) ++
        level_field_errors(rule_module, fields_by_type) ++
        preparation_errors(inventory_rules, {declared?, fields_by_type}) ++
        roll_errors(data, declared?) ++
        filter_errors(data, {fields_by_type, RuleModule.level_fields(rule_module)})

    if errors == [], do: :ok, else: {:error, {:unknown_field_reference, errors}}
  end

  # Whether `field` is a structural key a concept may carry, or a field of
  # `type_id` (`:any`: of some type). `level` is structural but refused as
  # metadata, so config reading it would read nothing.
  defp declared?(fields_by_type, :any, field) do
    carried_structural?(field) or
      Enum.any?(fields_by_type, fn {_type_id, fields} -> Map.has_key?(fields, field) end)
  end

  defp declared?(fields_by_type, type_id, field) do
    carried_structural?(field) or
      Map.has_key?(Map.get(fields_by_type, type_id, %{}), field)
  end

  defp carried_structural?(@level_key), do: false
  defp carried_structural?(field), do: MapSet.member?(@structural_keys, field)

  defp character_list_errors(rule_module, declared?) do
    for %{label: label, metadata_key: key} <- rule_module.character_lists,
        is_binary(key),
        not declared?.(:any, key),
        do:
          "module.toml: character_list #{inspect(label)} collects #{inspect(key)}, " <>
            "which no concept type's schema declares"
  end

  defp contribution_errors(rule_module, declared?) do
    Enum.flat_map(rule_module.metadata_contributions, fn mc ->
      from =
        if declared?.(mc.from_type, mc.from_field),
          do: [],
          else: [
            "module.toml: metadata_contributions from #{mc.from_type} reads " <>
              "#{inspect(mc.from_field)}, which isn't a field of #{mc.from_type}"
          ]

      filters =
        for %{filter_field: field} <- mc.label_filters,
            is_binary(field),
            not declared?.(mc.to_type, field),
            do:
              "module.toml: metadata_contributions to #{mc.to_type} filters on " <>
                "#{inspect(field)}, which isn't a field of #{mc.to_type}"

      from ++ filters
    end)
  end

  # A level is compared as a number, so a level field is an integer field
  # of its type's schema; a structural key, which no schema declares,
  # can't be one.
  defp level_field_errors(%RuleModule{} = rule_module, fields_by_type) do
    for {type_id, field} <- Enum.sort(RuleModule.level_fields(rule_module)),
        problem = integer_field_problem(fields_by_type, type_id, field),
        do: "module.toml: #{type_id}'s level_field #{inspect(field)} #{problem}"
  end

  defp integer_field_problem(fields_by_type, type_id, field) do
    case Map.fetch(Map.get(fields_by_type, type_id, %{}), field) do
      {:ok, %Field{type: :integer}} ->
        nil

      {:ok, %Field{type: type}} ->
        "is a #{type} field of #{type_id}; a level field must be an integer"

      :error ->
        "isn't a field of #{type_id}"
    end
  end

  defp preparation_errors(%InventoryRules{types: types}, {declared?, fields_by_type}) do
    for {type_id, %{preparation: %InventoryRules.PreparationConfig{} = prep}} <-
          Enum.sort(types || %{}),
        message <-
          prep_field_errors(type_id, prep, declared?) ++
            prep_level_field_errors(type_id, prep, fields_by_type) ++
            pool_errors(type_id, prep, declared?),
        do: message
  end

  defp prep_field_errors(type_id, prep, declared?) do
    for {key, field} <- [
          mode_field: prep.mode_field,
          pool_field: prep.pool_field,
          always_prepared: prep.always_prepared_metadata_key,
          auto_activate_when: prep.auto_activate_when_field
        ],
        is_binary(field),
        not declared?.(:any, field),
        do:
          "inventory_rules.toml: #{type_id} preparation's #{key} #{inspect(field)} " <>
            "is a field of no concept type"
  end

  # Read from each item concept's metadata, so a field of the inventory
  # type, and a level field like the type's own. A max_level_field caps
  # that level, so without one (named or defaulted) the pools would offer
  # nothing and every always-prepared concept would read as level 0.
  defp prep_level_field_errors(type_id, %{level_field: nil, max_level_field: max}, _)
       when is_binary(max) do
    [
      "inventory_rules.toml: #{type_id} preparation's max_level_field compares " <>
        "#{type_id}'s level, but neither the preparation nor #{type_id} (module.toml) " <>
        "names a level_field"
    ]
  end

  defp prep_level_field_errors(type_id, %{level_field: field}, fields_by_type) do
    problem = is_binary(field) && integer_field_problem(fields_by_type, type_id, field)

    if problem,
      do: [
        "inventory_rules.toml: #{type_id} preparation's level_field #{inspect(field)} #{problem}"
      ],
      else: []
  end

  defp pool_errors(type_id, prep, declared?) do
    for {pool_id, %{class_filter_field: field}} <- Enum.sort(prep.pools || %{}),
        is_binary(field),
        not declared?.(type_id, field),
        do:
          "inventory_rules.toml: #{type_id} preparation pool #{inspect(pool_id)} filters on " <>
            "#{inspect(field)}, which isn't a field of #{type_id}"
  end

  # A roll's dice_field may be a node of its target type instead.
  defp roll_errors(%{nodes: nodes, concept_metadata: concept_metadata}, declared?) do
    node_fields = MapSet.new(Map.keys(nodes), fn {type_id, _id, field} -> {type_id, field} end)

    for {{@roll_type, id}, %{"dice_field" => field, "target_type" => target}} <-
          Enum.sort(concept_metadata),
        is_binary(field) and is_binary(target),
        not declared?.(target, field),
        not MapSet.member?(node_fields, {target, field}),
        do:
          "roll.#{id}: dice_field #{inspect(field)} is neither a field of #{target} " <>
            "nor a node of one of its concepts"
  end

  # A filter matches a field only when it's a list, so a declared field of
  # another type would offer nothing as quietly as a misspelled one. A
  # level filter compares the offered type's level field.
  defp filter_errors(%{concept_metadata: concept_metadata}, {fields_by_type, level_fields}) do
    for %Selection{} = selection <- Selections.all(concept_metadata, []),
        filter = selection_filter(selection, concept_metadata),
        message <-
          level_filter_errors(selection, filter, level_fields) ++
            for(
              {key, field} <- filter_fields(selection, filter),
              message <- list_field_errors(selection, key, field, fields_by_type),
              do: message
            ),
        do: message
  end

  # A progression's filter isn't on its Selection.
  defp selection_filter(%Selection{route: :progression, from: from}, concept_metadata),
    do: concept_metadata[from]["filter"]

  defp selection_filter(%Selection{filter: filter}, _concept_metadata), do: filter

  # Without a level field every concept of the type is level 0, so only a
  # filter that can't match 0 is wrong. `min_level = 0` with
  # `max_level_node` stays: a progression offering a type without levels
  # (skills, feats) uses max_level_node to earn its slots level by level.
  defp level_filter_errors(%Selection{path: path, type: type_id}, filter, level_fields)
       when is_map(filter) and not is_map_key(level_fields, type_id) do
    for key <- @level_filter_keys,
        Map.has_key?(filter, key),
        not matches_level_zero?(key, filter[key]),
        do:
          "#{path}: filter #{key} = #{inspect(filter[key])} matches no #{type_id}: " <>
            "#{type_id} names no level_field (module.toml), so every #{type_id} is level 0"
  end

  defp level_filter_errors(_selection, _filter, _level_fields), do: []

  defp matches_level_zero?("level", level), do: level == 0
  defp matches_level_zero?("min_level", min), do: is_number(min) and min <= 0

  # A choice's filter refuses active_in (OptionFilter), so it's read only
  # on progressions.
  defp filter_fields(%Selection{route: :progression}, filter),
    do: named_fields(filter, ~w(field_includes active_in))

  defp filter_fields(%Selection{}, filter), do: named_fields(filter, ~w(field_includes))

  defp named_fields(filter, keys) when is_map(filter) do
    for key <- keys,
        %{"field" => field} when is_binary(field) <- [filter[key]],
        do: {key, field}
  end

  defp named_fields(_filter, _keys), do: []

  defp list_field_errors(%Selection{path: path, type: type_id}, key, field, fields_by_type) do
    case Map.fetch(Map.get(fields_by_type, type_id, %{}), field) do
      {:ok, %Field{type: :list}} ->
        []

      {:ok, %Field{type: type}} ->
        [
          "#{path}: filter #{key} reads #{inspect(field)}, a #{type} field of #{type_id}, " <>
            "but it matches only a list"
        ]

      :error ->
        [
          "#{path}: filter #{key} reads #{inspect(field)}, which isn't a field of #{type_id}"
        ]
    end
  end

  # What decides where a structural key may be: the reserved type owning
  # each type-scoped key, the class type and the appliable types.
  defp placement(rule_module) do
    %{
      owners:
        for(
          {owner, keys} <- Vocabulary.type_scoped_metadata_keys(),
          key <- keys,
          into: %{},
          do: {key, owner}
        ),
      class_type: rule_module.class_concept_type,
      granted: granted(rule_module),
      appliable: AppliedRules.appliable_types(rule_module)
    }
  end

  defp granted(%RuleModule{class_concept_type: nil}), do: []

  defp granted(rule_module),
    do: RuleModule.granted_keys(rule_module, rule_module.class_concept_type)

  defp check_node_collisions(nodes, fields_by_type) do
    nodes
    |> Map.keys()
    |> Enum.filter(fn {type_id, _id, field} ->
      Map.has_key?(fields_by_type[type_id] || %{}, field)
    end)
    |> Enum.group_by(fn {type_id, _id, field} -> {type_id, field} end, &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{type_id, field}, ids} ->
      "schemas/#{type_id}.toml: field #{inspect(field)} is also a node on " <>
        Enum.map_join(Enum.sort(ids), ", ", &"#{type_id}.#{&1}")
    end)
    |> case do
      [] -> :ok
      errors -> {:error, {:invalid_schema, errors}}
    end
  end

  defp validate_metadata(concept_metadata, fields_by_type, placement) do
    concepts = concept_metadata |> Map.keys() |> MapSet.new()

    for {{type_id, id}, meta} <- Enum.sort(concept_metadata),
        fields = Map.get(fields_by_type, type_id, %{}),
        message <- concept_errors(meta, {type_id, fields}, placement, concepts),
        do: "#{type_id}.#{id}: #{message}"
  end

  defp concept_errors(meta, {type_id, fields}, placement, concepts) do
    key_errors =
      meta
      |> Map.keys()
      |> Enum.sort()
      |> Enum.flat_map(&key_errors(&1, meta, {type_id, fields}, placement))

    key_errors ++
      fields_errors(meta, fields, &inspect/1, concepts) ++
      multiclass_errors(meta, {type_id, fields}, placement, concepts)
  end

  # A multiclass table's own keys; the rest are granted lists, read in
  # place of the class's fields of the same name.
  @multiclass_keys ~w(prerequisite choices)

  defp multiclass_errors(
         %{@multiclass_key => %{} = table},
         {type_id, _fields} = type,
         placement,
         concepts
       )
       when type_id == placement.class_type do
    for {key, value} <- table |> Map.drop(@multiclass_keys) |> Enum.sort(),
        message <- multiclass_key_errors({key, value}, type, placement, concepts),
        do: message
  end

  defp multiclass_errors(_meta, _type_and_fields, _placement, _concepts), do: []

  defp multiclass_key_errors({key, value}, {type_id, fields}, placement, concepts) do
    path = ~s("#{@multiclass_key}".#{key})

    cond do
      key not in placement.granted -> ["#{path} is never read: #{granted_names(placement)}"]
      Map.has_key?(fields, key) -> value_errors(value, fields[key], path, concepts)
      true -> ["unknown field #{path} (#{declares(type_id, fields)})"]
    end
  end

  defp granted_names(%{granted: []}),
    do: "no character list or metadata contribution makes a multiclass table grant anything"

  defp granted_names(%{granted: keys}),
    do: "a multiclass table only grants #{Enum.join(Enum.sort(keys), ", ")}"

  defp key_errors(@level_key, _meta, _type_and_fields, _placement),
    do: [
      ~s|"level" is read by nothing: a concept's level is the field its type names | <>
        "as level_field (module.toml)"
    ]

  # Read by the engine's sheets as a boolean, on any concept: nothing else
  # checks it (pc_available is PcAvailability's).
  defp key_errors(@hidden_key, %{@hidden_key => value}, _type_and_fields, _placement)
       when not is_boolean(value),
       do: [~s|"hidden" must be true or false, got: #{inspect(value)}|]

  defp key_errors(key, meta, {type_id, fields}, placement) do
    cond do
      MapSet.member?(@structural_keys, key) -> misplaced(key, type_id, meta, placement)
      Map.has_key?(fields, key) -> []
      true -> ["unknown field #{inspect(key)} (#{declares(type_id, fields)})"]
    end
  end

  # A structural key is allowed on every concept, but some are read only
  # on some concepts; anywhere else they'd silently do nothing.
  defp misplaced(key, type_id, meta, placement) do
    case misplacement(key, type_id, meta, placement) do
      nil -> []
      where -> ["#{inspect(key)} is read only on #{where}"]
    end
  end

  defp misplacement(@multiclass_key, type_id, _meta, %{class_type: class_type})
       when type_id != class_type do
    if class_type,
      do: "concepts of the class_concept_type, #{inspect(class_type)}",
      else: "concepts of a class_concept_type, which the system doesn't declare"
  end

  defp misplacement("decisions", _type_id, meta, _placement) do
    unless InstanceRules.instantiable?(meta), do: "a concept with fixed_values"
  end

  defp misplacement(key, type_id, _meta, %{owners: owners, appliable: appliable}) do
    owned_elsewhere(Map.get(owners, key), type_id) || outside_appliable(key, type_id, appliable)
  end

  defp owned_elsewhere(nil, _type_id), do: nil
  defp owned_elsewhere(type_id, type_id), do: nil
  defp owned_elsewhere(owner, _type_id), do: "#{owner} concepts"

  defp outside_appliable(key, type_id, appliable) do
    if key in Vocabulary.appliable_metadata_keys() do
      unless type_id in appliable, do: "concepts of an appliable_concept_types type"
    end
  end

  defp declares(type_id, fields) when map_size(fields) == 0, do: "#{type_id} declares no fields"

  defp declares(type_id, fields),
    do: "#{type_id} declares: #{fields |> Map.keys() |> Enum.sort() |> Enum.join(", ")}"

  # The errors for every declared field of `map`, a concept's metadata or
  # a table value. `path` renders a field's name as it's shown in a
  # message: `"damages"` at the top, `"damages"[0].dice` inside a table.
  defp fields_errors(map, fields, path, concepts) do
    for {name, field} <- Enum.sort(fields),
        message <- field_errors(Map.get(map, name), field, path.(name), concepts),
        do: message
  end

  defp field_errors(nil, %Field{required: true}, path, _concepts),
    do: ["missing required field #{path}"]

  defp field_errors(nil, _field, _path, _concepts), do: []
  defp field_errors(value, field, path, concepts), do: value_errors(value, field, path, concepts)

  defp value_errors(value, %Field{type: :string}, _path, _concepts) when is_binary(value), do: []

  defp value_errors(value, %Field{type: :boolean}, _path, _concepts) when is_boolean(value),
    do: []

  defp value_errors(value, %Field{type: :integer} = field, path, _concepts)
       when is_integer(value),
       do: bound_errors(value, field, path)

  defp value_errors(value, %Field{type: :number} = field, path, _concepts) when is_number(value),
    do: bound_errors(value, field, path)

  defp value_errors(value, %Field{type: :dice}, _path, _concepts)
       when is_integer(value) and value >= 0,
       do: []

  defp value_errors(value, %Field{type: :dice} = field, path, _concepts) when is_binary(value) do
    if dice_notation?(value), do: [], else: mismatch(value, field, path)
  end

  defp value_errors(value, %Field{type: :enum, values: values}, path, _concepts)
       when is_binary(value) do
    if value in values,
      do: [],
      else: ["field #{path} is #{inspect(value)}, expected one of: #{Enum.join(values, ", ")}"]
  end

  defp value_errors(value, %Field{type: :concept, concept_type: type_id}, path, concepts)
       when is_binary(value) do
    if MapSet.member?(concepts, {type_id, value}),
      do: [],
      else: ["field #{path} names #{type_id} #{inspect(value)}, which isn't declared"]
  end

  defp value_errors(value, %Field{type: :list, of: element}, path, concepts)
       when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, index} ->
      value_errors(item, element, "#{path}[#{index}]", concepts)
    end)
  end

  defp value_errors(value, %Field{type: :table, fields: fields}, path, concepts)
       when is_map(value) do
    unknown =
      for key <- value |> Map.keys() |> Enum.sort(),
          not Map.has_key?(fields, key),
          do:
            "unknown field #{path}.#{key} (expected: #{fields |> Map.keys() |> Enum.sort() |> Enum.join(", ")})"

    unknown ++ fields_errors(value, fields, &"#{path}.#{&1}", concepts)
  end

  defp value_errors(value, field, path, _concepts), do: mismatch(value, field, path)

  defp dice_notation?(value) do
    case {Integer.parse(value), Dice.parse(value)} do
      {{amount, ""}, _dice} -> amount >= 0
      {_not_whole, {:ok, _dice}} -> true
      _neither -> false
    end
  end

  defp mismatch(value, field, path),
    do: ["field #{path} is #{inspect(value)}, expected #{expectation(field)}"]

  defp expectation(%Field{type: :string}), do: "a string"
  defp expectation(%Field{type: :integer}), do: "an integer"
  defp expectation(%Field{type: :number}), do: "a number"
  defp expectation(%Field{type: :boolean}), do: "true or false"
  defp expectation(%Field{type: :dice}), do: "dice notation (e.g. \"2d6+3\") or a whole number"
  defp expectation(%Field{type: :enum, values: values}), do: "one of: #{Enum.join(values, ", ")}"
  defp expectation(%Field{type: :concept, concept_type: type_id}), do: "a #{type_id} ID"
  defp expectation(%Field{type: :list}), do: "a list"
  defp expectation(%Field{type: :table}), do: "a table"

  defp bound_errors(value, %Field{min: min, max: max}, path) do
    below_min(value, min, path) ++ above_max(value, max, path)
  end

  defp below_min(value, min, path) when is_number(min) and value < min,
    do: ["field #{path} is #{inspect(value)}, expected at least #{min}"]

  defp below_min(_value, _min, _path), do: []

  defp above_max(value, max, path) when is_number(max) and value > max,
    do: ["field #{path} is #{inspect(value)}, expected at most #{max}"]

  defp above_max(_value, _max, _path), do: []
end
