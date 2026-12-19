defmodule ExTTRPGDev.RuleSystem.ActivationRules do
  @moduledoc """
  Activation prerequisites: what a character must meet to set a boolean
  field of an inventory item true (equip it, attune it, prepare it), and
  what a refused attempt costs.

  A concept of an inventory type may declare an `activation` table, keyed
  by boolean fields of its type (see `ExTTRPGDev.RuleSystem.InventoryRules`):

  ```toml
  [equipment.naveket.activation.equipped]
  requires = "character_trait('alignment').neutral == 1"

  [equipment.naveket.activation.attuned]
  requires = "character_trait('alignment').neutral == 1"
  on_refused = {applies = {type = "condition", id = "exhaustion", add_levels = 1}}
  ```

  - `requires` *(formula, required)* — evaluated against the character's
    resolved nodes as they are before the change. True as an effect's
    `when` is: a boolean, or a number other than 0. While it's false,
    setting the field true on an item of the concept is refused.
  - `on_refused` *(table, optional)* — what a refused attempt does. Its
    one key, `applies`, is a concept to apply, in the form a resource
    action's `applies` takes (`type`, `id`, `level` or `add_levels`, and
    optional `ends_on` / `lasts`; see `ExTTRPGDev.RuleSystem.ResourceRules`).
    The attempt happened, so the consequence applies; only the field stays
    as it was.

  ## When it's checked

  Whenever a field becomes true on an item: `ExTTRPGDev.Characters.set_item_field/5`,
  `ExTTRPGDev.Characters.add_item/5` (a field given true) and
  `ExTTRPGDev.Characters.activate/5` (the items a preparation newly
  prepares). Setting a field false is never gated, nor is setting it true
  on an item that already has it true.

  It's checked when the field is set, never again: an item already active
  stays active if the character later stops meeting `requires`, as an
  answered choice stays answered when its `option_available_when` stops
  holding.

  ## What fails the load

  - `activation` on a concept that isn't of an inventory type, or that
    isn't a table of tables
  - a key that isn't one of the boolean fields of the concept's type
  - an entry with keys other than `requires` and `on_refused`, or without
    `requires`
  - a `requires` that isn't a formula string, doesn't parse, or reads a
    node that doesn't exist
  - an `on_refused` with keys other than `applies`, or an `applies` that a
    resource action's would fail on (an unknown concept, one that isn't of
    an `appliable_concept_types` type, a bad level or duration)
  - a field that items get true without the check: one whose schema
    `default` is true (items granted by choices and added by preparations
    take the defaults), the `activation_field` of a type with
    `add_on_progression` (which may set it true as it adds the item), or
    one a `starting_equipment` entry's `fields` sets true for the concept
  """

  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystem.InventoryRules.FieldSchema
  alias ExTTRPGDev.RuleSystem.InventoryRules.TypeConfig
  alias ExTTRPGDev.RuleSystem.ResourceRules
  alias ExTTRPGDev.RuleSystem.Vocabulary

  @activation_key Vocabulary.activation_key()
  @entry_keys ~w(requires on_refused)

  @typedoc """
  A field's prerequisite: its `requires` formula, and its `on_refused`
  consequence as the concept to apply and `apply_concept/5`'s options
  (`nil` when it declares none).
  """
  @type requirement :: %{
          requires: String.t(),
          on_refused: {{String.t(), String.t()}, keyword()} | nil
        }

  @doc """
  The prerequisite for setting `field` true on an item of concept
  `{type_id, concept_id}`, or `nil` when it has none.
  """
  @spec requirement(map(), {String.t(), String.t()}, String.t()) :: requirement() | nil
  def requirement(concept_metadata, concept, field) do
    case get_in(concept_metadata, [concept, @activation_key, field]) do
      %{"requires" => requires} = entry ->
        %{requires: requires, on_refused: on_refused(entry["on_refused"])}

      _ ->
        nil
    end
  end

  defp on_refused(%{"applies" => applies}), do: ResourceRules.parse_applies(applies)
  defp on_refused(_), do: nil

  @doc """
  Checks every concept's `activation` against the system (see "What fails
  the load"). `appliable_types` are the system's `appliable_concept_types`,
  which an `on_refused`'s `applies` must name. Reads each appliable
  concept's `levels` and the system's time units, so runs after the checks
  of both.

  Returns `:ok`, or the first problem found:

  - `{:invalid_activation, message}`
  - `{:undefined_ref, message}` — a `requires` reads a node that doesn't
    exist
  """
  @spec validate(InventoryRules.t(), map(), map(), [String.t()]) ::
          :ok | {:error, {:invalid_activation | :undefined_ref, String.t()}}
  def validate(%InventoryRules{} = rules, concept_metadata, nodes, appliable_types) do
    known = ResourceRules.known(nodes, concept_metadata, appliable_types)

    problem =
      concept_metadata
      |> Enum.filter(fn {_concept, meta} -> is_map_key(meta, @activation_key) end)
      |> Enum.sort()
      |> Enum.find_value(fn {concept, meta} ->
        check_concept(rules, concept, meta[@activation_key], known)
      end)

    problem || check_starting_equipment(concept_metadata)
  end

  defp check_concept(rules, {type_id, id}, activation, known) do
    path = "#{type_id}('#{id}').#{@activation_key}"

    case {InventoryRules.type_config(rules, type_id), activation} do
      {nil, _} ->
        error("#{path} is only for concepts of an inventory type, and #{type_id} isn't one")

      {config, %{} = fields} ->
        fields
        |> Enum.sort()
        |> Enum.find_value(fn {field, entry} ->
          check_field(config, type_id, {"#{path}.#{field}", field, entry}, known)
        end)

      {_config, other} ->
        error("#{path} must be a table of item fields, got: #{inspect(other)}")
    end
  end

  defp check_field(%TypeConfig{} = config, type_id, {path, field, entry}, known) do
    case config.schema[field] do
      %FieldSchema{type: :boolean, default: true} ->
        error(
          "#{path}: #{field} defaults to true, so items would get it without " <>
            "the check; gate a field that defaults to false"
        )

      %FieldSchema{type: :boolean} ->
        check_unchecked_activation(config, path, field) || check_entry(path, entry, known)

      %FieldSchema{} ->
        error("#{path}: #{inspect(field)} isn't a boolean field")

      nil ->
        error("#{path}: #{inspect(field)} isn't a field of #{type_id} items")
    end
  end

  # An add_on_progression may set the activation field true as it adds
  # the item (auto_activate), without the check.
  defp check_unchecked_activation(
         %TypeConfig{activation_field: field, add_on_progression: [_ | _]},
         path,
         field
       ),
       do:
         error(
           "#{path}: #{field} is the activation_field of a type with " <>
             "add_on_progression, which may set it true without the check"
         )

  defp check_unchecked_activation(_config, _path, _field), do: nil

  defp check_entry(path, %{} = entry, known) do
    extra = entry |> Map.keys() |> Enum.reject(&(&1 in @entry_keys)) |> Enum.sort()

    cond do
      extra != [] ->
        error("#{path} has unknown keys: #{Enum.join(extra, ", ")}")

      not is_map_key(entry, "requires") ->
        error("#{path} needs requires")

      true ->
        check_requires(path, entry["requires"], known) ||
          check_on_refused(path, entry["on_refused"], known)
    end
  end

  defp check_entry(path, other, _known),
    do: error("#{path} must be a table of requires and on_refused, got: #{inspect(other)}")

  defp check_requires(path, formula, known) when is_binary(formula),
    do: ResourceRules.check_formula(path <> ".requires", formula, known, :invalid_activation)

  defp check_requires(path, other, _known),
    do: error("#{path}.requires must be a formula string, got: #{inspect(other)}")

  defp check_on_refused(_path, nil, _known), do: nil

  defp check_on_refused(path, %{"applies" => applies} = on_refused, known)
       when map_size(on_refused) == 1 do
    case ResourceRules.check_applies(path <> ".on_refused.applies", applies, known) do
      {:error, {_tag, message}} -> error(message)
      nil -> nil
    end
  end

  defp check_on_refused(path, other, _known),
    do: error("#{path}.on_refused must be a table of applies, got: #{inspect(other)}")

  # Starting equipment is added without the check, so a gated field
  # starts false and is set true through Characters.set_item_field/5.
  defp check_starting_equipment(concept_metadata) do
    Enum.find_value(Enum.sort(concept_metadata), :ok, fn
      {{type_id, id}, %{"starting_equipment" => [_ | _] = specs}} ->
        Enum.find_value(specs, &starting_problem(concept_metadata, "#{type_id}('#{id}')", &1))

      _ ->
        nil
    end)
  end

  defp starting_problem(
         concept_metadata,
         owner,
         %{"type" => item_type, "id" => item_id, "fields" => %{} = fields}
       ) do
    Enum.find_value(Enum.sort(fields), fn
      {field, true} ->
        if requirement(concept_metadata, {item_type, item_id}, field),
          do:
            error(
              "#{owner}.starting_equipment sets #{item_type}('#{item_id}').#{field}, " <>
                "which has an activation requirement; an item starts with it false " <>
                "and is set true through Characters.set_item_field/5"
            )

      _ ->
        nil
    end)
  end

  defp starting_problem(_concept_metadata, _owner, _spec), do: nil

  defp error(message), do: {:error, {:invalid_activation, message}}
end
