defmodule ExTTRPGDev.RuleSystem.InventoryRules do
  @moduledoc """
  Parsed inventory rules for a rule system, loaded from `inventory_rules.toml`.

  Defines typed inventories, each with its own field schema, activation verbs, and
  optional preparation config. A character can hold items of any declared inventory
  type. The inventory type id matches the concept type that populates it (e.g.
  `"equipment"`, `"spell"`).

  If a rule system has no `inventory_rules.toml`, an empty `InventoryRules` is
  used — no concept types are inventoriable.

  ## Activation caps

  A boolean field may declare `max_active`, a formula over the character's
  nodes: at most that many of the character's items of the type may have
  the field true (the SRD's three attuned magic items). It is checked when
  a field is set or an item is added (`ExTTRPGDev.Characters.set_item_field/5`,
  `ExTTRPGDev.Characters.add_item/5`), never again: items already over a
  cap that has since dropped stay as they are.

  ```toml
  [inventory_type.equipment.schema.attuned]
  type = "boolean"
  default = false
  max_active = "3"
  ```

  It isn't allowed on the `activation_field` of a type with `preparation`
  or `add_on_progression`, which set that field without the cap (a
  preparation has its own). Nor, since items are also built without
  counting caps (starting equipment, choices that grant items, a
  preparation's added items), may a capped field default to true or be
  set true in a `starting_equipment` entry's `fields`: every item starts
  with it false.

  ## Required fields

  A concept of an inventory type may name one of its type's boolean
  fields as `requires_field`: its contributions and roll modifiers apply
  only while the item carrying it has that field true
  (`ExTTRPGDev.Characters.InventoryItem.in_effect?/2`). Without it they
  apply while the item is carried, gated only by their own `when`. The load
  fails on a concept of another type, or a field that isn't one of the
  type's booleans (`validate_required_fields/2`). Such a concept may only be
  selected into the inventory: a choice without `grants_to = "inventory"`,
  a table entry, a creature or its decisions, or a building choice reaching
  it fails the load, since any of them would make it active, its effects
  applying with no item (`validate_required_field_selections/3`).

  ```toml
  [equipment.cloak_of_protection]
  requires_field = "attuned"
  ```

  ## Preparation per preparing concept

  A type's `preparation` reads the concept the character prepares
  through: a chosen concept (a class, in the SRD) whose metadata has the
  preparation's `mode_field`. `cap_field` and `max_level_field` name
  fields of that concept: how many items it may prepare
  (`class('wizard').preparation_cap`) and the highest item level it may
  prepare (`class('wizard').max_spell_level`), compared with each item
  concept's `level_field`. `level_field` is optional: left out, it's the
  inventory type's own `level_field` (see "Level fields" in
  `ExTTRPGDev.RuleSystem.RuleModule`); with `max_level_field`, one of the
  two must name it, or the load fails. Without `max_level_field`, or when
  the concept lacks that node, nothing above level 0 is eligible. A preparation still
  naming `max_level_node`, which this replaced, fails the load with
  `{:invalid_preparation, message}`.

  ```toml
  [inventory_type.spell.preparation]
  mode_field      = "preparation_mode"
  cap_field       = "preparation_cap"
  level_field     = "spell_level"
  max_level_field = "max_spell_level"
  ```

  ## Activation prerequisites

  A concept of an inventory type may also say what a character must meet
  to set one of these fields true on an item of it, and what a refused
  attempt does (`activation`): see `ExTTRPGDev.RuleSystem.ActivationRules`.
  """

  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.Selections
  alias ExTTRPGDev.RuleSystem.Vocabulary

  # The routes that make a selected concept active, which a requires_field
  # concept may not be selected by (validate_required_field_selections/3).
  # Inventory choices select items, a progression's picks aren't active,
  # and grants can't go to inventory types (GrantRules). A table choice
  # selects through its table's entries, checked as entries.
  @activating_routes [:choice, :table_entry, :creature, :creature_decision, :building_choice]

  defmodule FieldSchema do
    @moduledoc """
    Schema definition for a single inventory item instance field.

    `max_active` is the activation cap formula of a boolean field, or `nil`
    (see "Activation caps" in `ExTTRPGDev.RuleSystem.InventoryRules`).
    """
    defstruct [:name, :type, :default, :min, :max, :values, :max_active]
  end

  defmodule ProgressionConfig do
    @moduledoc """
    Config for a `character_progression` that feeds resolved selections into an
    inventory type automatically (via the `resolve_choice` hook).
    """
    defstruct [:progression, auto_activate: false]
  end

  defmodule PoolConfig do
    @moduledoc "Config for one eligible preparation pool (e.g. class_spells or spellbook)."
    defstruct [:class_filter_field, :scope_type, :scope_id, :management]
  end

  defmodule PreparationConfig do
    @moduledoc """
    Config for preparation-managed inventory types (e.g. spell inventory).

    Drives `Characters.activate/5`: eligible-pool computation, cap enforcement,
    always-prepared resolution, and auto-activation for all-known classes.
    """
    @type t :: %__MODULE__{}

    defstruct [
      :mode_field,
      :activation_mode,
      :pool_field,
      :cap_field,
      :level_field,
      :max_level_field,
      :always_prepared_metadata_key,
      :auto_activate_when_field,
      :auto_activate_when_value,
      pools: %{}
    ]
  end

  defmodule TypeConfig do
    @moduledoc "Configuration for a single typed inventory."
    defstruct [
      :activate_command,
      :deactivate_command,
      :activation_field,
      schema: %{},
      add_on_progression: [],
      preparation: nil
    ]
  end

  defstruct types: %{}

  @type t :: %__MODULE__{types: %{optional(String.t()) => %TypeConfig{}}}

  @doc """
  Builds an `InventoryRules` struct from a decoded TOML map.

  Returns `{:ok, %InventoryRules{}}` or `{:error, reason}`.
  """
  def from_map(map) do
    types_map = Map.get(map, "inventory_type", %{})

    result =
      Enum.reduce_while(types_map, {:ok, %{}}, fn {type_id, type_map}, {:ok, acc} ->
        case parse_type_config(type_map) do
          {:ok, config} -> {:cont, {:ok, Map.put(acc, type_id, config)}}
          error -> {:halt, error}
        end
      end)

    case result do
      {:ok, types} -> {:ok, %__MODULE__{types: types}}
      error -> error
    end
  end

  @doc "Returns true if the given concept type can appear in any inventory."
  def inventoriable?(%__MODULE__{types: types}, concept_type) do
    Map.has_key?(types, concept_type)
  end

  @doc "Returns default field values for items of the given inventory type."
  def default_fields(%__MODULE__{types: types}, type_id) do
    case Map.fetch(types, type_id) do
      {:ok, %TypeConfig{schema: schema}} ->
        Map.new(schema, fn {name, field_schema} -> {name, field_schema.default} end)

      :error ->
        %{}
    end
  end

  @doc "Returns the field schema map for a given inventory type."
  def type_schema(%__MODULE__{types: types}, type_id) do
    case Map.fetch(types, type_id) do
      {:ok, %TypeConfig{schema: schema}} -> schema
      :error -> %{}
    end
  end

  @doc "Returns the `TypeConfig` for a given type id, or `nil` if not found."
  def type_config(%__MODULE__{types: types}, type_id) do
    Map.get(types, type_id)
  end

  @doc """
  Returns `{type_id, TypeConfig}` for the type whose `activate_command` or
  `deactivate_command` matches `verb`, or `nil` if not found.
  """
  def type_for_activate_command(%__MODULE__{types: types}, verb) do
    Enum.find_value(types, fn {type_id, config} ->
      if config.activate_command == verb or config.deactivate_command == verb do
        {type_id, config}
      end
    end)
  end

  @doc """
  Returns the `ProgressionConfig` for the given progression id within an inventory
  type, or `nil` if the progression does not feed that type.
  """
  def progression_config(%__MODULE__{types: types}, type_id, progression_id) do
    case Map.fetch(types, type_id) do
      {:ok, %TypeConfig{add_on_progression: progressions}} ->
        Enum.find(progressions, &(&1.progression == progression_id))

      :error ->
        nil
    end
  end

  @doc """
  Returns `{type_id, ProgressionConfig}` for the inventory type that the given
  progression feeds into, or `nil` if none.
  """
  def type_for_progression(%__MODULE__{types: types}, progression_id) do
    Enum.find_value(types, fn {type_id, %TypeConfig{add_on_progression: progressions}} ->
      prog = Enum.find(progressions, &(&1.progression == progression_id))
      if prog, do: {type_id, prog}
    end)
  end

  @doc "Returns all `{type_id, TypeConfig}` pairs that have a preparation config."
  def preparation_types(%__MODULE__{types: types}) do
    Enum.filter(types, fn {_id, config} -> config.preparation != nil end)
  end

  @doc """
  `rules` with each preparation lacking a `level_field` given its
  inventory type's, from `level_fields` (`RuleModule.level_fields/1`).
  """
  @spec with_level_fields(t(), %{String.t() => String.t()}) :: t()
  def with_level_fields(%__MODULE__{types: types} = rules, level_fields) do
    types =
      Map.new(types || %{}, fn
        {type_id, %TypeConfig{preparation: %PreparationConfig{level_field: nil} = prep} = config} ->
          {type_id, %{config | preparation: %{prep | level_field: level_fields[type_id]}}}

        entry ->
          entry
      end)

    %{rules | types: types}
  end

  @doc """
  The activation cap formula of field `field` of inventory type `type_id`,
  or `nil` when it has none.
  """
  @spec max_active(t(), String.t(), String.t()) :: String.t() | nil
  def max_active(%__MODULE__{} = rules, type_id, field) do
    case type_schema(rules, type_id) do
      %{^field => %FieldSchema{max_active: formula}} -> formula
      _ -> nil
    end
  end

  @doc """
  Checks every activation cap formula against the system's `nodes`: each
  must parse and read only nodes that exist. `:ok`, or
  `{:error, {:invalid_max_active, message}}` for the first that doesn't.
  """
  @spec validate(t(), map()) :: :ok | {:error, {:invalid_max_active, String.t()}}
  def validate(%__MODULE__{types: types}, nodes) do
    caps =
      for {type_id, %TypeConfig{schema: schema}} <- Enum.sort(types),
          {name, %FieldSchema{max_active: formula}} <- Enum.sort(schema),
          formula != nil,
          do: {"#{type_id}.#{name}", formula}

    problem = Enum.find_value(caps, fn {field, formula} -> cap_problem(field, formula, nodes) end)

    if problem, do: {:error, {:invalid_max_active, problem}}, else: :ok
  end

  @doc """
  Checks every concept's `requires_field`: the concept must be of an
  inventory type, and the field one of that type's boolean fields. `:ok`,
  or `{:error, {:invalid_requires_field, message}}` for the first that
  isn't.
  """
  @spec validate_required_fields(t(), map()) ::
          :ok | {:error, {:invalid_requires_field, String.t()}}
  def validate_required_fields(%__MODULE__{} = rules, concept_metadata) do
    key = Vocabulary.requires_field_key()

    problem =
      concept_metadata
      |> Enum.filter(fn {_key, meta} -> is_map_key(meta, key) end)
      |> Enum.sort()
      |> Enum.find_value(fn {{type_id, id}, meta} ->
        case required_field_problem(rules, type_id, meta[key]) do
          nil -> nil
          message -> "#{type_id}('#{id}').#{key} #{message}"
        end
      end)

    if problem, do: {:error, {:invalid_requires_field, problem}}, else: :ok
  end

  @doc """
  Checks that nothing selects a concept with `requires_field` other than
  into the inventory. A concept selected any other way is active through
  the selecting decision, and an active concept's effects apply with no
  item to read the field from. Checked:

  - a choice without `grants_to = "inventory"` that offers it (its
    `options`, or without them every concept of its type)
  - a table entry naming it
  - an instantiable concept: itself, and a concept its `decisions` select
  - a building choice (`building_types`, the module's character choice
    concept types) of its type

  A progression's picks aren't active, and grants can't go to inventory
  types (`GrantRules`). `:ok`, or
  `{:error, {:invalid_requires_field, message}}` for the first.
  """
  @spec validate_required_field_selections(map(), [String.t()], %{String.t() => String.t()}) ::
          :ok | {:error, {:invalid_requires_field, String.t()}}
  def validate_required_field_selections(concept_metadata, building_types, level_fields) do
    key = Vocabulary.requires_field_key()

    required =
      for {concept, %{^key => field}} <- concept_metadata, into: %{}, do: {concept, field}

    if required == %{},
      do: :ok,
      else: find_required_selection(concept_metadata, {building_types, level_fields}, required)
  end

  defp find_required_selection(concept_metadata, {building_types, level_fields}, required) do
    problem =
      concept_metadata
      |> Selections.all(building_types)
      |> Enum.filter(&(&1.route in @activating_routes))
      |> Enum.find_value(fn selection ->
        selection
        |> Selections.concepts(concept_metadata, level_fields)
        |> Enum.find_value(&required_selection_error(selection.path, &1, required[&1]))
      end)

    if problem, do: {:error, {:invalid_requires_field, problem}}, else: :ok
  end

  defp required_selection_error(_path, _concept, nil), do: nil

  defp required_selection_error(path, {type_id, id}, field) do
    "#{path} selects #{type_id}('#{id}'), whose effects apply only while an inventory " <>
      "item of it has #{field} true; select it into the inventory (a choice with " <>
      "grants_to = \"inventory\") instead"
  end

  @doc """
  Checks every concept's `starting_equipment`: no entry's `fields` may set
  a field with a `max_active` cap to true. Starting equipment is added
  without counting caps, which are evaluated per character, so a capped
  field starts false and is turned on through
  `ExTTRPGDev.Characters.set_item_field/5`. `:ok`, or
  `{:error, {:invalid_starting_equipment, message}}` for the first that
  does.
  """
  @spec validate_starting_equipment(t(), map()) ::
          :ok | {:error, {:invalid_starting_equipment, String.t()}}
  def validate_starting_equipment(%__MODULE__{} = rules, concept_metadata) do
    problem =
      for {{type_id, id}, %{"starting_equipment" => [_ | _] = specs}} <-
            Enum.sort(concept_metadata),
          %{"type" => item_type, "id" => item_id, "fields" => %{} = fields} <- specs,
          {field, true} <- Enum.sort(fields),
          max_active(rules, item_type, field) != nil do
        "#{type_id}('#{id}').starting_equipment sets #{item_type}('#{item_id}').#{field}, " <>
          "which has a max_active cap; an item starts with it false and is " <>
          "set true through Characters.set_item_field/5"
      end
      |> List.first()

    if problem, do: {:error, {:invalid_starting_equipment, problem}}, else: :ok
  end

  defp required_field_problem(%__MODULE__{types: types}, type_id, field) do
    case {types[type_id], field} do
      {nil, _} ->
        "is only for concepts of an inventory type, and #{type_id} isn't one"

      {%TypeConfig{schema: schema}, field} when is_binary(field) ->
        case schema[field] do
          %FieldSchema{type: :boolean} -> nil
          %FieldSchema{} -> "names #{inspect(field)}, which isn't a boolean field"
          nil -> "names #{inspect(field)}, which isn't a field of #{type_id} items"
        end

      {_config, field} ->
        "must be a field name, got: #{inspect(field)}"
    end
  end

  defp cap_problem(field, formula, nodes) do
    case Expression.parse(formula) do
      {:ok, _ast} ->
        case Enum.find(Expression.extract_refs(formula), &(not Map.has_key?(nodes, &1))) do
          nil ->
            nil

          {type_id, concept_id, node_field} ->
            "#{field}: max_active reads #{type_id}('#{concept_id}').#{node_field}, " <>
              "which isn't a node"
        end

      {:error, {:parse_error, message}} ->
        "#{field}: max_active #{inspect(formula)} doesn't parse: #{message}"
    end
  end

  # --- Parsing ---

  defp parse_type_config(type_map) do
    with {:ok, schema} <- parse_schema(Map.get(type_map, "schema", %{})),
         {:ok, preparation} <- parse_preparation(Map.get(type_map, "preparation")) do
      config = %TypeConfig{
        activate_command: type_map["activate_command"],
        deactivate_command: type_map["deactivate_command"],
        activation_field: type_map["activation_field"],
        schema: schema,
        add_on_progression: parse_progressions(Map.get(type_map, "add_on_progression", [])),
        preparation: preparation
      }

      with :ok <- check_uncapped_activation(config), do: {:ok, config}
    end
  end

  # A preparation's activate and an add_on_progression's auto_activate set
  # the activation field without counting against a max_active.
  defp check_uncapped_activation(%TypeConfig{activation_field: field, schema: schema} = config) do
    case {bulk_activated?(config), schema[field]} do
      {true, %FieldSchema{max_active: cap}} when cap != nil ->
        {:error,
         {:invalid_max_active,
          "#{field}: max_active isn't allowed on the activation_field of a type " <>
            "with preparation or add_on_progression"}}

      _ ->
        :ok
    end
  end

  defp bulk_activated?(%TypeConfig{preparation: nil, add_on_progression: []}), do: false
  defp bulk_activated?(%TypeConfig{}), do: true

  defp parse_schema(schema_map) do
    Enum.reduce_while(schema_map, {:ok, %{}}, fn {field_name, field_map}, {:ok, acc} ->
      case parse_field_schema(field_name, field_map) do
        {:ok, field_schema} -> {:cont, {:ok, Map.put(acc, field_name, field_schema)}}
        error -> {:halt, error}
      end
    end)
  end

  defp parse_progressions(list) do
    Enum.map(list, fn prog_map ->
      %ProgressionConfig{
        progression: prog_map["progression"],
        auto_activate: Map.get(prog_map, "auto_activate", false)
      }
    end)
  end

  defp parse_preparation(nil), do: {:ok, nil}

  # `max_level_node` was replaced by the preparing concept's
  # `max_level_field` (#222). Ignoring it would load a system whose casters
  # can prepare nothing, so it fails the load instead.
  defp parse_preparation(%{"max_level_node" => _}) do
    {:error,
     {:invalid_preparation,
      "preparation.max_level_node is no longer read: name the preparing concept's " <>
        "field with max_level_field (e.g. max_level_field = \"max_spell_level\")"}}
  end

  defp parse_preparation(prep_map) do
    always = prep_map["always_prepared"] || %{}
    auto_when = prep_map["auto_activate_when"] || %{}

    with {:ok, pools} <- parse_pools(Map.get(prep_map, "pool", %{})) do
      {:ok,
       %PreparationConfig{
         mode_field: prep_map["mode_field"],
         activation_mode: prep_map["activation_mode"],
         pool_field: prep_map["pool_field"],
         cap_field: prep_map["cap_field"],
         level_field: prep_map["level_field"],
         max_level_field: prep_map["max_level_field"],
         always_prepared_metadata_key: always["metadata_key"],
         auto_activate_when_field: auto_when["class_field"],
         auto_activate_when_value: auto_when["class_value"],
         pools: pools
       }}
    end
  end

  defp parse_pools(pool_map) do
    Enum.reduce_while(pool_map, {:ok, %{}}, fn {name, pm}, {:ok, acc} ->
      case parse_pool_config(pm) do
        {:ok, config} -> {:cont, {:ok, Map.put(acc, name, config)}}
        error -> {:halt, error}
      end
    end)
  end

  defp parse_pool_config(pool_map) do
    with {:ok, management} <- parse_management(pool_map["management"]) do
      {:ok,
       %PoolConfig{
         class_filter_field: pool_map["class_filter_field"],
         scope_type: pool_map["scope_type"],
         scope_id: pool_map["scope_id"],
         management: management
       }}
    end
  end

  defp parse_management("add_remove"), do: {:ok, :add_remove}
  defp parse_management("toggle_field"), do: {:ok, :toggle_field}
  defp parse_management(other), do: {:error, {:unknown_pool_management, other}}

  defp parse_field_schema(name, map) do
    with {:ok, type} <- parse_type(map["type"]),
         {:ok, max_active} <- parse_max_active(name, type, map["max_active"]),
         :ok <- check_capped_default(name, max_active, map["default"]) do
      {:ok,
       %FieldSchema{
         name: name,
         type: type,
         default: map["default"],
         min: map["min"],
         max: map["max"],
         values: map["values"],
         max_active: max_active
       }}
    end
  end

  # Items are built with the default, by paths that don't count caps
  # (choice-granted and preparation-added items), so a capped field
  # starts false and is turned on through set_item_field.
  defp check_capped_default(name, cap, true) when cap != nil,
    do:
      {:error,
       {:invalid_max_active,
        "#{name}: max_active isn't allowed with default = true, " <>
          "which would make every item added count against the cap"}}

  defp check_capped_default(_name, _cap, _default), do: :ok

  defp parse_max_active(_name, _type, nil), do: {:ok, nil}

  defp parse_max_active(name, type, _cap) when type != :boolean,
    do: {:error, {:invalid_max_active, "#{name}: max_active is only for boolean fields"}}

  defp parse_max_active(_name, :boolean, cap) when is_binary(cap), do: {:ok, cap}

  defp parse_max_active(_name, :boolean, cap) when is_integer(cap) and cap >= 0,
    do: {:ok, Integer.to_string(cap)}

  defp parse_max_active(name, :boolean, cap),
    do:
      {:error,
       {:invalid_max_active,
        "#{name}: max_active must be a formula string or a whole number, got: #{inspect(cap)}"}}

  defp parse_type("boolean"), do: {:ok, :boolean}
  defp parse_type("float"), do: {:ok, :float}
  defp parse_type("integer"), do: {:ok, :integer}
  defp parse_type("enum"), do: {:ok, :enum}
  defp parse_type(other), do: {:error, {:unknown_field_type, other}}
end
