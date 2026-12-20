defmodule ExTTRPGDev.Characters.InventoryItem do
  @moduledoc """
  An instance of an inventoriable concept in a character's inventory.

  Holds a reference to a concept (by type and id) and a map of instance fields
  as defined by the rule system's `inventory_rules.toml`. Field values are
  validated against the per-type schema when creating or updating items.

  `source` is the `{type_id, concept_id}` the item was picked for, when
  the route that added it records one:

  - a selection progression with a `source` (see
    `ExTTRPGDev.RuleSystem.ProgressionRules`): a spell learned as a wizard
    is the wizard's;
  - a choice that grants items: the concept whose choice it is (a High
    Elf's cantrip is the High Elf's);
  - starting equipment: the concept that lists it;
  - a preparation's added items: the class preparing them.

  `nil` for an item added directly (`ExTTRPGDev.Characters.add_item/5`).

  `granted` is `true` for an item a grant gave (see
  `ExTTRPGDev.Characters.GrantedItems`), which is removed when the grant
  lapses; every other item is `false`, and no grant removes it, even one
  of the same concept from the same source.

  `unknown_fields` holds the saved item's JSON keys this version of the
  library doesn't know, kept so they're written back on save (see
  `ExTTRPGDev.Characters.UnknownFields`). `fields` is free-form, so it's
  saved and loaded whole and needs no such handling.
  """

  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystem.InventoryRules.FieldSchema
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @requires_field_key Vocabulary.requires_field_key()

  @type t :: %__MODULE__{}

  defstruct [
    :concept_type,
    :concept_id,
    :fields,
    source: nil,
    granted: false,
    unknown_fields: %{}
  ]

  @doc """
  Creates a new `InventoryItem`, merging defaults with any provided fields and
  validating against the system's inventory rules for that type.

  Returns `{:ok, %InventoryItem{}}` or `{:error, reason}`.
  """
  def new(concept_type, concept_id, %InventoryRules{} = inventory_rules, custom_fields \\ %{}) do
    if InventoryRules.inventoriable?(inventory_rules, concept_type) do
      fields =
        Map.merge(InventoryRules.default_fields(inventory_rules, concept_type), custom_fields)

      schema = InventoryRules.type_schema(inventory_rules, concept_type)

      case validate_fields(fields, schema) do
        :ok ->
          {:ok, %__MODULE__{concept_type: concept_type, concept_id: concept_id, fields: fields}}

        error ->
          error
      end
    else
      {:error, {:not_inventoriable, concept_type}}
    end
  end

  @doc """
  Updates a single field value on an inventory item, validating against the
  schema for the item's concept type.

  Returns `{:ok, updated_item}` or `{:error, reason}`.
  """
  def set_field(%__MODULE__{} = item, field_name, value, %InventoryRules{} = inventory_rules) do
    schema = InventoryRules.type_schema(inventory_rules, item.concept_type)

    with {:ok, field_schema} <- fetch_schema_field(schema, field_name),
         :ok <- validate_field_value(value, field_schema) do
      {:ok, %{item | fields: Map.put(item.fields, field_name, value)}}
    end
  end

  @doc """
  The item's fields, with its type's schema default for each it lacks: an
  item saved before its type's schema gained a field reads as having the
  default. Read fields through this rather than `fields`, which holds
  only what the item was saved or built with. Without inventory rules
  (`nil`, a system built without them) there are no defaults.
  """
  @spec fields(%__MODULE__{}, InventoryRules.t() | nil) :: map()
  def fields(%__MODULE__{} = item, nil), do: item.fields || %{}

  def fields(%__MODULE__{} = item, %InventoryRules{} = inventory_rules) do
    inventory_rules
    |> InventoryRules.default_fields(item.concept_type)
    |> Map.merge(item.fields || %{})
  end

  @doc """
  Whether the item's concept applies while carried: its contributions and
  roll modifiers apply only when the field its concept's `requires_field`
  names is true on the item (see `fields/2`), and always when it names
  none.
  """
  @spec in_effect?(%__MODULE__{}, map()) :: boolean()
  def in_effect?(%__MODULE__{} = item, %LoadedSystem{} = system) do
    case system.concept_metadata[{item.concept_type, item.concept_id}] do
      %{@requires_field_key => field} -> fields(item, system.inventory_rules)[field] == true
      _ -> true
    end
  end

  defp validate_fields(fields, schema) do
    Enum.reduce_while(fields, :ok, &validate_field_entry(&1, &2, schema))
  end

  defp validate_field_entry({name, value}, :ok, schema) do
    with {:ok, field_schema} <- fetch_schema_field(schema, name),
         :ok <- validate_field_value(value, field_schema) do
      {:cont, :ok}
    else
      error -> {:halt, error}
    end
  end

  defp fetch_schema_field(schema, name) do
    case Map.fetch(schema, name) do
      {:ok, _} = ok -> ok
      :error -> {:error, {:unknown_field, name}}
    end
  end

  defp validate_field_value(value, %FieldSchema{type: :boolean}) when is_boolean(value), do: :ok

  defp validate_field_value(_, %FieldSchema{type: :boolean}),
    do: {:error, {:invalid_type, :boolean}}

  defp validate_field_value(value, %FieldSchema{type: :float} = schema)
       when is_float(value) or is_integer(value),
       do: validate_range(value * 1.0, schema)

  defp validate_field_value(_, %FieldSchema{type: :float}), do: {:error, {:invalid_type, :float}}

  defp validate_field_value(value, %FieldSchema{type: :integer} = schema) when is_integer(value),
    do: validate_range(value, schema)

  defp validate_field_value(_, %FieldSchema{type: :integer}),
    do: {:error, {:invalid_type, :integer}}

  defp validate_field_value(value, %FieldSchema{type: :enum, values: values})
       when is_binary(value) do
    if value in values, do: :ok, else: {:error, {:invalid_enum_value, value, values}}
  end

  defp validate_field_value(_, %FieldSchema{type: :enum}), do: {:error, {:invalid_type, :enum}}

  defp validate_range(value, %FieldSchema{min: min}) when is_number(min) and value < min,
    do: {:error, {:below_minimum, value, min}}

  defp validate_range(value, %FieldSchema{max: max}) when is_number(max) and value > max,
    do: {:error, {:above_maximum, value, max}}

  defp validate_range(_, _), do: :ok
end
