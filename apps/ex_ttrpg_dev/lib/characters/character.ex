defmodule ExTTRPGDev.Characters.Character do
  alias __MODULE__

  alias ExTTRPGDev.Characters.{
    AppliedConcept,
    Decision,
    Effects,
    GrantedItems,
    InventoryItem,
    Metadata,
    UnknownFields
  }

  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystem.Node
  alias ExTTRPGDev.RuleSystem.Versioning
  alias ExTTRPGDev.RuleSystems.LoadedSystem
  alias ExTTRPGDev.Slug

  @moduledoc """
  Definition of an individual character.

  - `generated_values` — map of `{type_id, concept_id, field_name} => integer` for leaf nodes
  - `effects` — list of `%Effect{target: {type_id, concept_id, field_name}, value: integer}`
    for currently active items, feats, statuses etc. (defaults to [])
  - `decisions` — list of `%Decision{scope: nil | {type_id, concept_id}, choice: string,
    selection: string | nil, text: string | nil}` recording each choice made for the character:
    a concept selection, or text (a table entry or the player's own words) (defaults to [])
  - `inventory` — list of `%InventoryItem{}` representing items the character is carrying
    (defaults to [])
  - `pending_choice_slots` — list of `%{progression_id: string, earned_at_level: integer, max_level_cap: integer}`
    tracking unresolved selection slots with the max concept level available when they were earned.
    A slot loaded with JSON keys this version doesn't know also has `unknown_fields` (defaults to [])
  - `level_classes` — the class concept IDs that gained each level after the first, in order
    (`["fighter", "wizard"]` means level 2 went to fighter and level 3 to wizard). Level 1 is
    the class chosen at creation. Levels the character has but this list doesn't reach went to
    that first class. Only meaningful in systems that declare a `class_concept_type`
    (defaults to [])
  - `resource_usage` — table-time usage of the system's resources, as
    `%{resource_id => %{used: n, temporary: n}}`: how much of each resource is spent, and
    its temporary pool (e.g. temporary hit points). Only usage is stored; the current value
    is derived from the resource's max (see `ExTTRPGDev.Characters.resources/2`). A
    resource with `keeps = "current"` also records `counted_max`, the max its usage was
    counted against, so what was left survives a change to the max. A resource without
    an entry is unused. An entry loaded with JSON keys this version
    doesn't know also has `unknown_fields` (defaults to %{})
  - `applied_concepts` — the concepts applied to the character (conditions, states such as
    raging), as `%AppliedConcept{}` entries in the order they were first applied, at most one
    per concept. Each is active while applied (see
    `ExTTRPGDev.Characters.apply_concept/5`) (defaults to [])
  - `linked_characters` — other characters this one holds, by a label the caller
    chooses: `%{label => %Character{}}`, e.g. a Wild Shape form, a familiar or a
    mount (see `ExTTRPGDev.Characters.instantiate/3`). A linked character is
    embedded, not referenced: it's saved and loaded with this one, keeps its own
    values, decisions and resource usage, and has no existence of its own in the
    store. It must be of the owner's rule system, on the same release line (see
    `check_linked_characters/1`) (defaults to %{})
  - `unknown_fields` — the saved character's top-level JSON keys this version
    of the library doesn't know (written by a newer one), kept so saving the
    character back doesn't lose them. Never read by the library (see
    `to_json_map/1` and `ExTTRPGDev.Characters.UnknownFields`) (defaults to %{})
  """
  @type pending_choice_slot :: %{
          optional(:unknown_fields) => UnknownFields.t(),
          required(:progression_id) => String.t(),
          required(:earned_at_level) => integer(),
          required(:max_level_cap) => integer() | nil
        }

  @type resource_usage :: %{
          optional(:unknown_fields) => UnknownFields.t(),
          optional(:counted_max) => non_neg_integer(),
          required(:used) => non_neg_integer(),
          required(:temporary) => non_neg_integer()
        }

  @type t :: %__MODULE__{
          name: String.t() | nil,
          generated_values: %{optional(Effect.node_key()) => integer()} | nil,
          metadata: Metadata.t() | nil,
          effects: [Effect.t()],
          decisions: [Decision.t()],
          inventory: [
            %InventoryItem{
              concept_type: String.t() | nil,
              concept_id: String.t() | nil,
              fields: %{optional(String.t()) => term()} | nil,
              source: {String.t(), String.t()} | nil,
              unknown_fields: UnknownFields.t()
            }
          ],
          pending_choice_slots: [pending_choice_slot()],
          level_classes: [String.t()],
          resource_usage: %{optional(String.t()) => resource_usage()},
          applied_concepts: [AppliedConcept.t()],
          linked_characters: %{optional(String.t()) => t()},
          unknown_fields: UnknownFields.t()
        }

  defstruct [
    :name,
    :generated_values,
    :metadata,
    effects: [],
    decisions: [],
    inventory: [],
    pending_choice_slots: [],
    level_classes: [],
    resource_usage: %{},
    applied_concepts: [],
    linked_characters: %{},
    unknown_fields: %{}
  ]

  @json_keys ~w(name generated_values effects inventory decisions pending_choice_slots
                level_classes resource_usage applied_concepts linked_characters metadata)
  @metadata_json_keys ~w(slug rule_system rule_system_version)
  @effect_json_keys ~w(target value)
  @inventory_item_json_keys ~w(concept_type concept_id fields source granted)
  @pending_choice_slot_json_keys ~w(progression_id earned_at_level max_level_cap)
  @resource_usage_json_keys ~w(used temporary counted_max)

  @doc """
  Generates a character for the given loaded rule system.
  Rolls dice for all generated nodes using the system's rolling methods.
  Accepts a list of decisions representing concept selections made during character creation.

  If any chosen concepts (race, class, background, etc.) declare `starting_equipment`,
  those items are automatically added to the character's inventory with default field values
  from the system's inventory schema.

  Raises if any starting-equipment spec in the chosen concepts' config is malformed
  (see `inventory_from_decisions/2`) — character generation reads system config that
  is expected to already be valid, same as an unknown rolling method.
  """
  def gen_character!(%LoadedSystem{} = system, decisions \\ []) do
    character_name = Faker.Person.name()

    generated_values =
      system.nodes
      |> Enum.filter(fn {_key, node} -> node.type == :generated end)
      |> Map.new(fn {node_key, node} ->
        {node_key, roll_generated_value(node, system.rolling_methods)}
      end)

    {:ok, %{items: starting_inventory, errors: errors}} =
      inventory_from_decisions(decisions, system)

    if errors != [] do
      raise "invalid starting-equipment spec(s): #{inspect(errors)}"
    end

    character = %Character{
      name: character_name,
      generated_values: generated_values,
      effects: [],
      decisions: decisions,
      inventory: starting_inventory,
      metadata: %Metadata{
        slug: slugify(character_name),
        rule_system: system.module.slug,
        rule_system_version: system.module.version
      }
    }

    # A grant that already holds gives its item from the start.
    GrantedItems.sync(system, character)
  end

  @doc """
  Encodes the character to a JSON-serializable map.
  Tuple keys in `generated_values` are encoded as `"type:id:field"` strings.
  Decision scopes are encoded as `null` (for nil) or `"type:id"` strings.
  Linked characters are encoded the same way, nested under their labels.

  ## Unknown fields

  A character saved by a newer version of the library can have fields this
  version doesn't know. `from_json/1` ignores them, but keeps them (in
  `unknown_fields`, on the character and on each nested object that can
  gain fields), and this writes them back unchanged, so loading and saving
  a character never loses what a newer version wrote. A field this version
  knows is always written from the struct, never from `unknown_fields`.

  A host that stores characters itself (see `ExTTRPGDev.Characters.Store`)
  must therefore persist the whole map this returns, not just the fields it
  recognises.
  """
  def to_json_map(%Character{} = char) do
    %{
      "name" => char.name,
      "generated_values" =>
        Map.new(char.generated_values, fn {{type, id, field}, value} ->
          {"#{type}:#{id}:#{field}", value}
        end),
      "effects" =>
        Enum.map(char.effects, fn %Effect{target: {type, id, field}, value: v} = effect ->
          %{"target" => "#{type}:#{id}:#{field}", "value" => v}
          |> UnknownFields.put(effect.unknown_fields, @effect_json_keys)
        end),
      "inventory" =>
        Enum.map(char.inventory, fn %InventoryItem{} = item ->
          %{
            "concept_type" => item.concept_type,
            "concept_id" => item.concept_id,
            "fields" => item.fields
          }
          |> put_item_source(item.source)
          |> put_granted(item.granted)
          |> UnknownFields.put(item.unknown_fields, @inventory_item_json_keys)
        end),
      "decisions" => Enum.map(char.decisions, &Decision.to_json_map/1),
      "pending_choice_slots" =>
        Enum.map(char.pending_choice_slots, &pending_choice_slot_to_json_map/1),
      "level_classes" => char.level_classes,
      "resource_usage" =>
        Map.new(char.resource_usage, fn {id, %{used: used, temporary: temporary} = entry} ->
          {id,
           %{"used" => used, "temporary" => temporary}
           |> put_counted_max(entry)
           |> UnknownFields.put(Map.get(entry, :unknown_fields, %{}), @resource_usage_json_keys)}
        end),
      "applied_concepts" => Enum.map(char.applied_concepts, &AppliedConcept.to_json_map/1),
      "linked_characters" =>
        Map.new(char.linked_characters, fn {label, linked} -> {label, to_json_map(linked)} end),
      "metadata" => metadata_to_json_map(char.metadata)
    }
    |> UnknownFields.put(char.unknown_fields, @json_keys)
  end

  # Slots are plain maps, so only one loaded with unknown keys has them.
  defp pending_choice_slot_to_json_map(
         %{progression_id: pid, earned_at_level: level, max_level_cap: cap} = slot
       ) do
    %{"progression_id" => pid, "earned_at_level" => level, "max_level_cap" => cap}
    |> UnknownFields.put(Map.get(slot, :unknown_fields, %{}), @pending_choice_slot_json_keys)
  end

  defp metadata_to_json_map(%Metadata{} = metadata) do
    %{
      "slug" => metadata.slug,
      "rule_system" => metadata.rule_system,
      "rule_system_version" => metadata.rule_system_version
    }
    |> UnknownFields.put(metadata.unknown_fields, @metadata_json_keys)
  end

  @doc """
  Deserializes a character from its JSON string representation.

  Returns `{:ok, character}`, or `{:error, {:invalid_character_data, message}}`
  if `json` is malformed or doesn't match the expected character shape,
  including a linked character of another rule system (see
  `check_linked_characters/1`).

  Fields the library doesn't know (written by a newer version) are ignored
  but kept, so `to_json_map/1` writes them back: see its "Unknown fields".
  """
  def from_json(json) when is_bitstring(json) do
    {:ok, parse_json!(json)}
  rescue
    e -> {:error, {:invalid_character_data, Exception.message(e)}}
  end

  @doc """
  Deserializes a character from its JSON string representation, raising on
  failure.

  See `from_json/1` for the non-raising variant.
  """
  def from_json!(json) when is_bitstring(json) do
    case from_json(json) do
      {:ok, character} -> character
      {:error, reason} -> raise "Failed to parse character JSON: #{inspect(reason)}"
    end
  end

  defp parse_json!(json) do
    character = json |> Jason.decode!() |> from_map!()

    case check_linked_characters(character) do
      :ok ->
        character

      {:error, {:linked_character_system_mismatch, path}} ->
        raise ArgumentError,
              "linked character #{inspect(path)} isn't of the owner's rule system " <>
                "#{inspect(character.metadata.rule_system)} on its release line"
    end
  end

  @doc """
  Checks that every linked character, at any depth, is under a string
  label and of its owner's rule system, on the same release line (see
  `ExTTRPGDev.RuleSystem.Versioning.same_release_line?/2`).

  Labels are saved as JSON object keys, so any other label (an atom)
  would come back as a different key after a save and load.

  A linked character is read in its owner's terms (a Wild Shape form's
  stats stand in for the owner's), and is evaluated with the owner's
  loaded system, so one from another system or release line can't be.

  `ExTTRPGDev.Characters.save_character/2` refuses a character that fails
  this, and `from_json/1` refuses one loaded from a file. Hosts that store
  characters themselves (via `to_json_map/1`) should call it before saving.

  Returns `:ok`, or the first problem found, where `path` is the labels
  leading to the offending link (`["mount", "rider"]` for a rider linked
  to a mount):

  - `{:error, {:invalid_linked_character_label, path}}` — the last label
    in `path` isn't a string
  - `{:error, {:linked_character_system_mismatch, path}}`
  """
  @spec check_linked_characters(t()) ::
          :ok
          | {:error,
             {:linked_character_system_mismatch | :invalid_linked_character_label, [term()]}}
  def check_linked_characters(%Character{} = owner) do
    owner.linked_characters
    |> Enum.sort_by(fn {label, _} -> label end)
    |> Enum.find_value(:ok, fn {label, linked} -> check_link(owner, label, linked) end)
  end

  # nil when the link and everything linked under it are valid.
  defp check_link(_owner, label, _linked) when not is_binary(label),
    do: {:error, {:invalid_linked_character_label, [label]}}

  defp check_link(owner, label, linked) do
    if same_system?(owner.metadata, linked.metadata) do
      case check_linked_characters(linked) do
        :ok -> nil
        {:error, {reason, path}} -> {:error, {reason, [label | path]}}
      end
    else
      {:error, {:linked_character_system_mismatch, [label]}}
    end
  end

  defp same_system?(
         %Metadata{rule_system: system} = owner,
         %Metadata{rule_system: system} = linked
       ) do
    Versioning.same_release_line?(owner.rule_system_version, linked.rule_system_version)
  end

  defp same_system?(_owner, _linked), do: false

  # Builds a character from its decoded JSON map (see to_json_map/1).
  defp from_map!(map) do
    generated_values =
      Map.new(map["generated_values"] || %{}, fn {key, value} ->
        [type, id, field] = String.split(key, ":", parts: 3)
        {{type, id, field}, value}
      end)

    effects =
      Enum.map(map["effects"] || [], fn %{"target" => target, "value" => v} = effect ->
        [type, id, field] = String.split(target, ":", parts: 3)

        %Effect{
          target: {type, id, field},
          value: v,
          unknown_fields: UnknownFields.take(effect, @effect_json_keys)
        }
      end)

    inventory =
      Enum.map(map["inventory"] || [], fn item ->
        %InventoryItem{
          concept_type: item["concept_type"],
          concept_id: item["concept_id"],
          fields: item["fields"] || %{},
          source: decode_item_source(item["source"]),
          granted: decode_granted(item["granted"]),
          unknown_fields: UnknownFields.take(item, @inventory_item_json_keys)
        }
      end)

    decisions = Enum.map(map["decisions"] || [], &Decision.from_json_map/1)

    pending_choice_slots =
      Enum.map(map["pending_choice_slots"] || [], &parse_pending_choice_slot/1)

    %Character{
      name: map["name"],
      generated_values: generated_values,
      effects: effects,
      inventory: inventory,
      decisions: decisions,
      pending_choice_slots: pending_choice_slots,
      level_classes: map["level_classes"] || [],
      resource_usage: parse_resource_usage(map["resource_usage"]),
      applied_concepts: parse_applied_concepts(map["applied_concepts"]),
      linked_characters: parse_linked_characters(map["linked_characters"]),
      metadata: parse_metadata(map["metadata"]),
      unknown_fields: UnknownFields.take(map, @json_keys)
    }
  end

  # A slot without unknown keys is shaped like one the library builds, so
  # loaded and freshly earned slots compare equal.
  defp parse_pending_choice_slot(slot) do
    parsed = %{
      progression_id: slot["progression_id"],
      earned_at_level: slot["earned_at_level"],
      max_level_cap: slot["max_level_cap"]
    }

    case UnknownFields.take(slot, @pending_choice_slot_json_keys) do
      unknown when unknown == %{} -> parsed
      unknown -> Map.put(parsed, :unknown_fields, unknown)
    end
  end

  defp parse_metadata(nil), do: raise(ArgumentError, ~s(missing required field "metadata"))

  defp parse_metadata(metadata) do
    %Metadata{
      slug: metadata["slug"],
      rule_system: metadata["rule_system"],
      rule_system_version: parse_rule_system_version(metadata["rule_system_version"]),
      unknown_fields: UnknownFields.take(metadata, @metadata_json_keys)
    }
  end

  defp parse_rule_system_version(version) when is_binary(version), do: version

  defp parse_rule_system_version(nil),
    do: raise(ArgumentError, ~s(missing required field "rule_system_version" in metadata))

  defp parse_rule_system_version(other),
    do: raise(ArgumentError, "rule_system_version must be a string, got: #{inspect(other)}")

  defp parse_applied_concepts(entries) when is_list(entries),
    do: Enum.map(entries, &AppliedConcept.from_json_map!/1)

  defp parse_applied_concepts(other), do: invalid_field!("applied_concepts", "a list", other)

  defp parse_linked_characters(linked) when is_map(linked),
    do: Map.new(linked, fn {label, map} -> {label, from_map!(map)} end)

  defp parse_linked_characters(other), do: invalid_field!("linked_characters", "an object", other)

  defp parse_resource_usage(usage) when is_map(usage) do
    Map.new(usage, fn {id, entry} ->
      parsed =
        %{
          used: usage_count!(id, entry, "used"),
          temporary: usage_count!(id, entry, "temporary")
        }
        |> parse_counted_max(id, entry)

      # Only an entry with unknown keys has them, as with pending-choice slots.
      case UnknownFields.take(entry, @resource_usage_json_keys) do
        unknown when unknown == %{} -> {id, parsed}
        unknown -> {id, Map.put(parsed, :unknown_fields, unknown)}
      end
    end)
  end

  defp parse_resource_usage(other), do: invalid_field!("resource_usage", "an object", other)

  defp invalid_field!(field, _expected, nil),
    do: raise(ArgumentError, ~s(missing required field "#{field}"))

  defp invalid_field!(field, expected, other),
    do: raise(ArgumentError, "#{field} must be #{expected}, got: #{inspect(other)}")

  # Usage of a resource that doesn't keep its current value, or one saved
  # before its system made it keep it: no counted max, and the usage
  # counts as stored.
  defp parse_counted_max(parsed, id, entry) do
    if Map.has_key?(entry, "counted_max"),
      do: Map.put(parsed, :counted_max, usage_count!(id, entry, "counted_max")),
      else: parsed
  end

  defp put_counted_max(json, %{counted_max: counted}), do: Map.put(json, "counted_max", counted)
  defp put_counted_max(json, _entry), do: json

  # An item's source is written as a decision's scope is ("type:id"), and
  # only when it has one, so other items keep their shape.
  # Written only for a granted item, so other items keep their shape.
  defp put_granted(json, true), do: Map.put(json, "granted", true)
  defp put_granted(json, _granted), do: json

  defp decode_granted(nil), do: false
  defp decode_granted(granted) when is_boolean(granted), do: granted

  defp decode_granted(other),
    do: raise(ArgumentError, "inventory item granted must be a boolean, got: #{inspect(other)}")

  defp put_item_source(json, nil), do: json
  defp put_item_source(json, {type, id}), do: Map.put(json, "source", "#{type}:#{id}")

  defp decode_item_source(nil), do: nil

  defp decode_item_source(source) do
    case is_binary(source) and String.split(source, ":", parts: 2) do
      [type, id] ->
        {type, id}

      _ ->
        raise ArgumentError,
              ~s|inventory item source must be a "type:id" string, got: #{inspect(source)}|
    end
  end

  # Usage counts whole units spent, so a negative or fractional count
  # (a hand-edited file) is malformed data, not something to clamp: a
  # negative `used` would put a resource above its max.
  defp usage_count!(id, entry, key) do
    case Map.get(entry, key, 0) do
      n when is_integer(n) and n >= 0 ->
        n

      other ->
        raise ArgumentError,
              "resource_usage #{inspect(id)} #{key} must be a non-negative integer, " <>
                "got: #{inspect(other)}"
    end
  end

  @doc """
  Computes the inventory items granted by a character's decisions: static
  `starting_equipment` on chosen concepts, plus items from equipment-choice
  sub-choices (`grants_to = "inventory"`). A concept attributed to the
  character but not applied (a root decision with `apply: false`, and the
  concepts its choices reach) grants neither. Each item records the
  concept it came from as its `source`: the concept listing it as
  starting equipment, or the concept whose choice picked it (a High Elf's
  cantrip is the High Elf's).

  Returns `{:ok, %{items: items, errors: errors}}`. `errors` reports a
  starting-equipment spec that was malformed — missing `"type"`/`"id"`, or
  failing inventory-item validation for a reason other than
  `{:not_inventoriable, _}` (declaring equipment for a type the system
  doesn't configure as inventoriable is intentional, not a mistake, and is
  silently skipped). Each entry is `%{spec: spec, reason: reason}`. A
  malformed spec contributes no item, but every other spec still resolves
  normally.
  """
  def inventory_from_decisions(decisions, system) do
    # A concept attributed but not applied (see
    # ExTTRPGDev.Characters.attributed_concepts/2) grants no equipment.
    attributed = Effects.attributed_concepts(decisions, system.concept_metadata)

    {static_items, static_errors} = starting_equipment_items(decisions, system)

    {chosen_items, chosen_errors} =
      decisions
      |> Enum.reject(&MapSet.member?(attributed, &1.scope))
      |> equipment_choice_items(system)

    {:ok, %{items: static_items ++ chosen_items, errors: static_errors ++ chosen_errors}}
  end

  defp starting_equipment_items(decisions, system) do
    decisions
    |> Enum.filter(&match?(%Decision{scope: nil, apply: true}, &1))
    |> Enum.reduce({[], []}, fn %{choice: type, selection: id}, {items_acc, errors_acc} ->
      specs =
        system.concept_metadata
        |> Map.get({type, id}, %{})
        |> Map.get("starting_equipment", [])

      {items, errors} = items_from_specs(specs, system.inventory_rules, {type, id})
      {items_acc ++ items, errors_acc ++ errors}
    end)
  end

  defp equipment_choice_items(decisions, system) do
    Enum.reduce(decisions, {[], []}, fn decision, {items_acc, errors_acc} ->
      case equipment_choice_spec(decision, system) do
        nil ->
          {items_acc, errors_acc}

        spec ->
          {items, errors} = items_from_specs([spec], system.inventory_rules, decision.scope)
          {items_acc ++ items, errors_acc ++ errors}
      end
    end)
  end

  defp equipment_choice_spec(
         %Decision{scope: {type, id}, choice: choice_id, selection: selected},
         system
       ) do
    choice_def =
      system.concept_metadata
      |> Map.get({type, id}, %{})
      |> Map.get("choices", %{})
      |> Map.get(choice_id, %{})

    if Map.get(choice_def, "grants_to") == "inventory" do
      %{"type" => choice_def["type"], "id" => selected}
    end
  end

  defp equipment_choice_spec(_decision, _system), do: nil

  defp items_from_specs(specs, inventory_rules, source) do
    Enum.reduce(specs, {[], []}, fn spec, {items_acc, errors_acc} ->
      case item_from_spec(spec, inventory_rules) do
        {:ok, item} -> {items_acc ++ [%{item | source: source}], errors_acc}
        :skip -> {items_acc, errors_acc}
        {:error, reason} -> {items_acc, errors_acc ++ [%{spec: spec, reason: reason}]}
      end
    end)
  end

  defp item_from_spec(%{"type" => type, "id" => id} = spec, %InventoryRules{} = inventory_rules) do
    custom_fields = Map.get(spec, "fields", %{})

    case InventoryItem.new(type, id, inventory_rules, custom_fields) do
      {:ok, item} -> {:ok, item}
      # Not every starting-equipment entry needs to be inventory-tracked
      # (e.g. a type the system declares but never configures as inventoriable).
      {:error, {:not_inventoriable, _type}} -> :skip
      {:error, reason} -> {:error, reason}
    end
  end

  defp item_from_spec(_spec, _inventory_rules), do: {:error, :missing_type_or_id}

  defp roll_generated_value(%Node{method: method_id}, rolling_methods) do
    method = resolve_rolling_method(method_id, rolling_methods)

    method.dice
    |> DiceLib.roll(roll_options(method.drop))
    |> Enum.sum()
  end

  # Any other drop value warns at load and is ignored (Loader).
  defp roll_options("lowest"), do: %{drop_lowest: 1}
  defp roll_options(_drop), do: %{}

  defp resolve_rolling_method(nil, rolling_methods) do
    case Enum.find(rolling_methods, fn {_id, method} -> method.default end) do
      {_id, method} ->
        method

      nil ->
        raise "generated node has no rolling method and no rolling method declares " <>
                "default = true; set one or add an explicit \"method\" to the node"
    end
  end

  defp resolve_rolling_method(method_id, rolling_methods) do
    Map.get(rolling_methods, method_id) ||
      raise "unknown rolling method #{inspect(method_id)}"
  end

  @doc """
  Converts a character name into its canonical slug.

  This is the single definition of the slug rules — any caller that derives
  a slug from a name (e.g. frontends creating characters) must use it, or
  characters saved under one slug become unfindable under another.

  ## Examples

      iex> ExTTRPGDev.Characters.Character.slugify("Mr. Whiskers")
      "mr_whiskers"

      iex> ExTTRPGDev.Characters.Character.slugify("D'Artagnan the Bold")
      "dartagnan_the_bold"

  Letters in any script are kept; anything that can't appear in a slug
  (path separators, quotes, brackets, ...) is dropped, so the result is
  always safe to use as a file name. Names with nothing usable slugify to
  `""`, which the store rejects as an invalid slug.

      iex> ExTTRPGDev.Characters.Character.slugify("Zoë")
      "zoë"

      iex> ExTTRPGDev.Characters.Character.slugify("../Sir 'Bob' [II]")
      "sir_bob_ii"

  """
  def slugify(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[!#$%&()*+,.:;<=>?@\^_`'{|}~-]/, "")
    |> String.replace(~r/\s/u, "_")
    |> String.replace(~r/[^\p{L}\p{M}\p{N}_]/u, "")
    |> String.normalize(:nfc)
    |> truncate_bytes(Slug.max_bytes())
  end

  # Cut at a grapheme boundary, so a multi-byte letter is never split.
  defp truncate_bytes(slug, max) when byte_size(slug) <= max, do: slug

  defp truncate_bytes(slug, max) do
    slug
    |> String.graphemes()
    |> Enum.reduce_while("", fn g, acc ->
      if byte_size(acc) + byte_size(g) <= max, do: {:cont, acc <> g}, else: {:halt, acc}
    end)
  end
end
