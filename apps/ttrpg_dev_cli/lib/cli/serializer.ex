defmodule ExTTRPGDev.CLI.Serializer do
  @moduledoc """
  Renders domain objects (LoadedSystem, Character, pending choices,
  inventory) into the plain maps the JSON protocol responds with.

  This module owns presentation only — option filtering and validation live
  in the `ExTTRPGDev.Characters` library.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.CLI.ConceptDisplay
  alias ExTTRPGDev.CLI.InstanceSheet
  alias ExTTRPGDev.RuleSystem.{GrantRules, InventoryRules, TableRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @table_type Vocabulary.table_type()

  def serialize_system(%LoadedSystem{module: mod}) do
    %{
      name: mod.name,
      slug: mod.slug,
      version: mod.version,
      publisher: mod.publisher,
      family: mod.family,
      series: mod.series,
      concept_types: Enum.map(mod.concept_types, &%{id: &1.id, name: &1.name})
    }
  end

  def serialize_concepts(%LoadedSystem{concept_metadata: meta}, concept_type) do
    concepts =
      meta
      |> Enum.filter(fn {{type, _id}, _} -> type == concept_type end)
      |> Enum.sort_by(fn {{_type, id}, _} -> id end)
      |> Enum.map(fn {{_type, id}, fields} ->
        %{id: id, name: Map.get(fields, "name", id)}
      end)

    %{concept_type: concept_type, concepts: concepts}
  end

  def serialize_character(
        %LoadedSystem{} = system,
        %Character{} = character,
        slug,
        display_mode,
        resolved \\ nil
      ) do
    resolved = resolved || elem(Characters.resolved_state(system, character), 1)
    active = Characters.active_concepts(system, character, resolved)
    resolved_by_concept = Enum.group_by(resolved, fn {{type, id, _field}, _} -> {type, id} end)
    inventory_ids = MapSet.new(character.inventory, &{&1.concept_type, &1.concept_id})

    %{
      name: character.name,
      rule_system: character.metadata.rule_system,
      slug: slug,
      instance: InstanceSheet.serialize(system, character),
      linked_characters: serialize_linked_characters(system, character),
      class_levels: serialize_class_levels(system, character),
      choices: serialize_choices(system, character, active),
      character_lists: serialize_character_lists(system, character, active, display_mode),
      concept_types:
        serialize_concept_type_values(system, resolved_by_concept, inventory_ids, active),
      selected_concepts: serialize_selected_concepts(system, character, display_mode)
    }
  end

  # The characters this one holds, by label, each with the concept it was
  # instantiated from (nil when it wasn't).
  defp serialize_linked_characters(system, character) do
    character.linked_characters
    |> Enum.sort_by(fn {label, _linked} -> label end)
    |> Enum.map(fn {label, linked} ->
      instance =
        case InstanceSheet.source(system, linked) do
          nil -> nil
          {type, id} -> get_in(system.concept_metadata, [{type, id}, "name"]) || id
        end

      %{label: label, name: linked.name, instance_of: instance}
    end)
  end

  # Each class the character has levels in, first class (its creation
  # choice) first, then in the order they were taken. Empty for a system
  # without class levels.
  defp serialize_class_levels(%LoadedSystem{} = system, %Character{} = character) do
    case Characters.class_levels(system, character) do
      {:ok, levels} ->
        class_type = system.module.class_concept_type

        first =
          Enum.find_value(character.decisions, fn
            %Decision{scope: nil, choice: ^class_type, selection: id} -> id
            _ -> nil
          end)

        [first | character.level_classes]
        |> Enum.uniq()
        |> Enum.filter(&Map.has_key?(levels, &1))
        |> Enum.map(fn id ->
          name = get_in(system.concept_metadata, [{class_type, id}, "name"]) || id
          %{id: id, name: name, level: levels[id]}
        end)

      {:error, :class_levels_not_enabled} ->
        []
    end
  end

  def serialize_choices_list(choices, system, display_mode) do
    Enum.map(choices, fn
      %{type: :pending, table: table_id} = c ->
        %{
          type: "pending",
          id: c.id,
          name: c.name,
          count: c.count,
          earned_at_level: Map.get(c, :earned_at_level),
          scope_type: c.scope_type,
          scope_id: c.scope_id
        }
        |> Map.merge(table_choice_fields(system, table_id, c.allow_custom_text))

      %{type: :pending, options: options} = c ->
        concept_type = pending_choice_concept_type(c, system)
        template = find_display_template(system, concept_type)

        rendered_options =
          Enum.map(options, fn id ->
            fields = system.concept_metadata[{concept_type, id}] || %{"name" => id}
            %{id: id, label: ConceptDisplay.render(template, fields, display_mode)}
          end)

        base = %{
          type: "pending",
          id: c.id,
          name: c.name,
          count: c.count,
          roll: Map.get(c, :roll),
          options: rendered_options,
          earned_at_level: Map.get(c, :earned_at_level)
        }

        scope_extras = %{scope_type: Map.get(c, :scope_type), scope_id: Map.get(c, :scope_id)}
        Map.merge(base, Map.reject(scope_extras, fn {_, v} -> is_nil(v) end))

      %{type: :pending} = c ->
        %{type: "pending", id: c.id, name: c.name, count: c.count, roll: Map.get(c, :roll)}

      %{type: :available} = c ->
        %{type: "available", id: c.id, name: c.name, roll: Map.get(c, :roll)}
    end)
  end

  def serialize_resolutions(resolutions, system) do
    Enum.map(resolutions, fn r ->
      selection_name =
        r.concept_type &&
          r.selection_id &&
          get_in(system.concept_metadata, [{r.concept_type, r.selection_id}, "name"])

      %{
        name: r.name,
        selection_id: r.selection_id,
        selection_name: selection_name,
        text: Map.get(r, :text),
        rolled_value: r.rolled_value,
        method: r.method,
        earned_at_level: r.earned_at_level
      }
    end)
  end

  def serialize_building_choices(%LoadedSystem{} = system) do
    Enum.map(system.module.character_building_choices, fn %{concept_type: concept_type} ->
      %{
        concept_type: concept_type,
        name: concept_type_name(system, concept_type),
        concepts: building_choice_options(system, concept_type)
      }
    end)
  end

  @doc """
  The concepts a building choice of `concept_type` offers, as
  `%{id, label}` sorted by id: the builder's list, and the only selections
  a building choice accepts.
  """
  def building_choice_options(%LoadedSystem{} = system, concept_type) do
    template = find_display_template(system, concept_type)
    root_ids = MapSet.new(Characters.root_concept_ids(system.concept_metadata, concept_type))

    system.concept_metadata
    |> Enum.filter(fn {{type, id}, _} ->
      type == concept_type and MapSet.member?(root_ids, id)
    end)
    |> Enum.sort_by(fn {{_type, id}, _} -> id end)
    |> Enum.map(fn {{_type, id}, fields} ->
      %{id: id, label: ConceptDisplay.render(template, fields, :default)}
    end)
  end

  @doc """
  A character building choice of `concept_type` the character hasn't
  made, as a pending choice: no scope (its answer is a root decision) and
  `building_choice: true`, which tells it apart from a progression, the
  other pending choice without one. Its `id` is the concept type, the
  `choice` resolve_choice takes for it.
  """
  def pending_building_choice(%LoadedSystem{} = system, concept_type) do
    %{
      type: "pending",
      id: concept_type,
      building_choice: true,
      name: concept_type_name(system, concept_type),
      count: 1,
      options: building_choice_options(system, concept_type)
    }
  end

  @doc """
  A concept type's display name, or its id when it has none.
  """
  def concept_type_name(%LoadedSystem{} = system, concept_type),
    do:
      Enum.find_value(
        system.module.concept_types,
        concept_type,
        &(&1.id == concept_type && &1.name)
      )

  def serialize_inventory(inventory) do
    inventory
    |> Enum.with_index()
    |> Enum.map(fn {%InventoryItem{} = item, index} ->
      %{
        index: index,
        concept_type: item.concept_type,
        concept_id: item.concept_id,
        fields: item.fields
      }
    end)
  end

  def serialize_concept_sub_choices(concept_type, concept_id, %Character{} = character, system) do
    scope_key = {concept_type, concept_id}
    choices = get_in(system.concept_metadata, [scope_key, "choices"]) || %{}

    choices
    |> Enum.flat_map(fn {choice_id, choice_def} ->
      resolved =
        Enum.count(character.decisions, &(&1.scope == scope_key and &1.choice == choice_id))

      pending_count = if choice_def["required"] == true, do: max(0, 1 - resolved), else: 0

      render_pending_sub_choice_entry(
        {choice_id, choice_def},
        scope_key,
        pending_count,
        character,
        system
      )
    end)
    |> Enum.sort_by(& &1.id)
  end

  defp serialize_selected_concepts(
         %LoadedSystem{} = system,
         %Character{} = character,
         display_mode
       ) do
    selection_progressions =
      system.concept_metadata
      |> Enum.filter(fn {{type, _id}, meta} ->
        type == "character_progression" and Map.has_key?(meta, "type")
      end)
      |> Map.new(fn {{_type, id}, meta} ->
        {id, %{concept_type: meta["type"], name: meta["name"] || id}}
      end)

    character.decisions
    |> Enum.filter(fn
      %Decision{scope: {"character_progression", prog_id}} ->
        Map.has_key?(selection_progressions, prog_id)

      _ ->
        false
    end)
    |> Enum.map(fn %Decision{scope: {"character_progression", prog_id}, selection: selection} ->
      prog = selection_progressions[prog_id]
      {prog.concept_type, prog.name, selection}
    end)
    |> Enum.uniq()
    |> Enum.map(fn {concept_type, progression_name, id} ->
      meta = system.concept_metadata[{concept_type, id}] || %{"name" => id}
      template = find_display_template(system, concept_type)
      label = ConceptDisplay.render(template, meta, display_mode)
      %{progression: progression_name, id: id, label: label}
    end)
    |> Enum.sort_by(fn %{progression: prog, label: label} -> {prog, label} end)
  end

  # The root building choices, then the character's other root decisions
  # (an instantiated creature's challenge rating), then each choice
  # answered with text (a bond, a personality trait) on an active concept,
  # in the order they were made. A root decision whose concept is
  # attributed but not applied (a drow's race) is marked `attributed`:
  # the character is that concept, without its mechanics.
  defp serialize_choices(%LoadedSystem{} = system, %Character{} = character, active) do
    attributed = Characters.attributed_concepts(system, character)

    building =
      Enum.flat_map(
        system.module.character_building_choices,
        &serialize_choice_entry(system, character, &1)
      )

    (building ++ other_root_decisions(system, character))
    |> Enum.map(&mark_attributed(&1, attributed))
    |> Kernel.++(text_answers(system, character, active))
  end

  defp mark_attributed(%{concept: concept} = entry, attributed) do
    entry = Map.delete(entry, :concept)
    if MapSet.member?(attributed, concept), do: Map.put(entry, :attributed, true), else: entry
  end

  # Root decisions of types character building doesn't ask for, which only
  # an instantiated character has (its concept's `decisions`). The concept
  # it was instantiated from has its own sheet section instead.
  defp other_root_decisions(system, character) do
    building = MapSet.new(system.module.character_building_choices, & &1.concept_type)
    source = InstanceSheet.source(system, character)

    for %Decision{scope: nil, choice: type, selection: id} when is_binary(id) <-
          character.decisions,
        not MapSet.member?(building, type),
        {type, id} != source do
      type_name =
        Enum.find_value(system.module.concept_types, type, &if(&1.id == type, do: &1.name))

      chain = concept_name_chain(character.decisions, system.concept_metadata, type, id)
      %{type_name: type_name, value: Enum.join(chain, " / "), concept: {type, id}}
    end
  end

  defp text_answers(system, character, active) do
    for %Decision{scope: {_type, _id} = scope, choice: choice_id, text: text}
        when is_binary(text) <- character.decisions,
        MapSet.member?(active, scope) do
      name = get_in(system.concept_metadata, [scope, "choices", choice_id, "name"]) || choice_id
      %{type_name: name, value: text}
    end
  end

  defp serialize_choice_entry(system, character, %{concept_type: type_id}) do
    root = Enum.find(character.decisions, &(&1.scope == nil and &1.choice == type_id))

    if root do
      type_name =
        Enum.find_value(system.module.concept_types, &if(&1.id == type_id, do: &1.name))

      chain =
        concept_name_chain(character.decisions, system.concept_metadata, type_id, root.selection)

      [
        %{
          type_name: type_name,
          value: Enum.join(chain, " / "),
          concept: {type_id, root.selection}
        }
      ]
    else
      []
    end
  end

  defp concept_name_chain(decisions, concept_metadata, type_id, concept_id) do
    name = get_in(concept_metadata, [{type_id, concept_id}, "name"]) || concept_id

    sub_names =
      concept_metadata
      |> Map.get({type_id, concept_id}, %{})
      |> Map.get("choices", %{})
      |> Enum.flat_map(&same_type_sub_chain(decisions, concept_metadata, type_id, concept_id, &1))

    [name | sub_names]
  end

  defp same_type_sub_chain(
         decisions,
         concept_metadata,
         type_id,
         concept_id,
         {choice_id, choice_def}
       ) do
    decision =
      Enum.find(decisions, &(&1.scope == {type_id, concept_id} and &1.choice == choice_id))

    case decision && selected_concept(choice_def, decision.selection, concept_metadata) do
      {^type_id, selected} -> concept_name_chain(decisions, concept_metadata, type_id, selected)
      _ -> []
    end
  end

  defp serialize_character_lists(system, character, active, display_mode) do
    ctx = {system, display_mode}

    system.module.character_lists
    |> Enum.map(&serialize_character_list_category(&1, ctx, character, active))
    |> Enum.reject(fn %{items: items} -> items == [] end)
  end

  defp serialize_character_list_category(cat, {system, display_mode}, character, active) do
    template = find_display_template(system, cat.concept_type)
    ids = collect_from_active(active, {system, character}, cat.metadata_key)

    items =
      case cat.concept_type do
        nil ->
          ids

        concept_type ->
          Enum.map(ids, fn id ->
            meta = system.concept_metadata[{concept_type, id}] || %{"name" => id}
            ConceptDisplay.render(template, meta, display_mode)
          end)
      end

    choice_template = find_display_template(system, cat.choice_concept_type)

    choice_items =
      case cat.choice_concept_type do
        nil ->
          []

        concept_type ->
          system
          |> held_answers(character)
          |> chosen_by_type(system.concept_metadata, concept_type)
          |> Enum.map(fn id ->
            meta = system.concept_metadata[{concept_type, id}] || %{"name" => id}
            ConceptDisplay.render(choice_template, meta, display_mode)
          end)
      end

    %{label: cat.label, items: (items ++ choice_items) |> Enum.uniq() |> Enum.sort()}
  end

  # Read through Characters.concept_metadata/3 so a multiclassed class
  # contributes the reduced lists of its multiclass table, not its own.
  defp collect_from_active(active, {system, character}, key) do
    active
    |> Enum.flat_map(fn concept_key ->
      system |> Characters.concept_metadata(character, concept_key) |> Map.get(key, [])
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # A table choice's selection is one of the table's concept entries, so
  # its type comes from the table, not the choice (whose type is "table").
  # The answers to choices of concepts the character has, as they count
  # toward its effects. A concept attributed but not applied (a creature's
  # race) isn't one, so the language its subrace chose isn't listed.
  defp held_answers(system, character) do
    held =
      for %Decision{scope: {_type, _id} = scope} <- Enum.uniq_by(character.decisions, & &1.scope),
          Characters.has_concept?(system, character, scope),
          into: MapSet.new(),
          do: scope

    Enum.filter(character.decisions, &MapSet.member?(held, &1.scope))
  end

  defp chosen_by_type(decisions, concept_metadata, type) do
    Enum.flat_map(decisions, fn
      %Decision{scope: {scope_type, scope_id}, choice: choice_id, selection: selection} ->
        choice_def =
          get_in(concept_metadata, [{scope_type, scope_id}, "choices", choice_id]) || %{}

        case choice_def["grants_to"] != "inventory" &&
               selected_concept(choice_def, selection, concept_metadata) do
          {^type, id} -> [id]
          _ -> []
        end

      _ ->
        []
    end)
  end

  # A decision whose choice is no longer defined (or has no type) selects
  # nothing the sheet can name.
  defp selected_concept(%{"type" => _} = choice_def, selection, concept_metadata),
    do: TableRules.selected_concept(choice_def, selection, concept_metadata)

  defp selected_concept(_choice_def, _selection, _concept_metadata), do: nil

  defp serialize_concept_type_values(
         %LoadedSystem{} = system,
         resolved_by_concept,
         inventory_ids,
         active
       ) do
    # Building choices and appliable types (conditions) list only what the
    # character has: every unapplied condition would otherwise be a row.
    choice_types =
      system.module.character_building_choices
      |> Enum.map(& &1.concept_type)
      |> Enum.concat(system.module.appliable_concept_types)
      |> MapSet.new()

    ctx = %{
      concept_metadata: system.concept_metadata,
      inventory_rules: system.inventory_rules,
      inventory_ids: inventory_ids,
      signed: MapSet.new(system.module.display_config.signed_fields),
      choice_types: choice_types,
      # Each has a `granted` node, so it has values whether or not the
      # character has it; listed only while granted.
      granted: GrantRules.granted_concepts(system.concept_metadata),
      active: active
    }

    Enum.flat_map(
      system.module.concept_types,
      &serialize_concept_type(&1, resolved_by_concept, ctx)
    )
  end

  defp serialize_concept_type(concept_type, resolved_by_concept, ctx) do
    inventoriable = InventoryRules.inventoriable?(ctx.inventory_rules, concept_type.id)
    choice_driven = MapSet.member?(ctx.choice_types, concept_type.id)

    concepts =
      ctx.concept_metadata
      |> Enum.filter(fn {{type, _id}, _} -> type == concept_type.id end)
      |> Enum.sort_by(fn {{_type, id}, _} -> id end)
      |> Enum.filter(fn {key, meta} ->
        Map.has_key?(resolved_by_concept, key) and
          not Map.get(meta, "hidden", false) and
          (not inventoriable or MapSet.member?(ctx.inventory_ids, key)) and
          (not (choice_driven or MapSet.member?(ctx.granted, key)) or
             MapSet.member?(ctx.active, key))
      end)

    if concepts == [] do
      []
    else
      entries = Enum.map(concepts, &serialize_concept_entry(&1, resolved_by_concept, ctx.signed))
      [%{id: concept_type.id, name: concept_type.name, concepts: entries}]
    end
  end

  defp serialize_concept_entry({{type, id}, meta}, resolved_by_concept, signed) do
    name = meta["name"] || id

    fields =
      resolved_by_concept[{type, id}]
      |> Enum.sort_by(fn {{_t, _i, field}, _} -> field end)
      |> Enum.map(fn {{_t, _i, field}, value} ->
        %{name: field, value: format_field_value(field, value, signed)}
      end)

    %{id: id, name: name, fields: fields}
  end

  defp format_field_value(field, value, signed) when is_integer(value) and value >= 0 do
    if MapSet.member?(signed, field), do: "+#{value}", else: "#{value}"
  end

  defp format_field_value(_field, value, _signed), do: "#{value}"

  defp pending_choice_concept_type(
         %{scope_type: scope_type, scope_id: scope_id, id: choice_id},
         system
       ) do
    get_in(system.concept_metadata, [{scope_type, scope_id}, "choices", choice_id, "type"])
  end

  defp pending_choice_concept_type(%{id: id}, system) do
    get_in(system.concept_metadata, [{"character_progression", id}, "type"])
  end

  # A table choice has no options: it's answered by rolling, picking one
  # of `rows` by its roll, or (when `allow_custom_text`) writing text. A
  # concept entry's row shows the concept's name. The loader rejects a
  # choice naming an undefined table, so `rows` is empty only for a
  # system changed under the caller; answering then reports the table.
  defp table_choice_fields(system, table_id, allow_custom_text) do
    rows =
      case Characters.table_rows(system, table_id) do
        {:ok, rows} -> rows
        {:error, {:unknown_table, _id}} -> []
      end

    %{
      table: table_id,
      allow_custom_text: allow_custom_text,
      rows: Enum.map(rows, &%{roll: &1.roll, label: table_entry_label(system, &1.entry)})
    }
  end

  @doc """
  How a table entry reads: its text, or the name of the concept it names.
  """
  def table_entry_label(_system, {:text, text}), do: text

  def table_entry_label(system, {:concept, type, id}),
    do: get_in(system.concept_metadata, [{type, id}, "name"]) || id

  defp find_display_template(system, concept_type) do
    Enum.find_value(system.module.concept_types, fn ct ->
      if ct.id == concept_type, do: ct.display_template
    end)
  end

  defp render_pending_sub_choice_entry(_choice, _scope, 0, _character, _system), do: []

  defp render_pending_sub_choice_entry(
         {choice_id, %{"type" => @table_type} = choice_def},
         {concept_type, concept_id},
         pending_count,
         _character,
         system
       ) do
    [
      %{
        type: "pending",
        id: choice_id,
        scope_type: concept_type,
        scope_id: concept_id,
        name: choice_def["name"] || choice_id,
        count: pending_count
      }
      |> Map.merge(
        table_choice_fields(system, choice_def["table"], choice_def["allow_custom_text"] == true)
      )
    ]
  end

  # The options are those resolve_choice and build_resolve_sub accept, so
  # the builder never offers one they would refuse.
  defp render_pending_sub_choice_entry(
         {choice_id, choice_def},
         {concept_type, concept_id} = scope,
         pending_count,
         character,
         system
       ) do
    choice_type = choice_def["type"]
    template = find_display_template(system, choice_type)

    rendered =
      system
      |> Characters.valid_sub_choices(scope, choice_def, character)
      |> Enum.map(fn id ->
        fields = system.concept_metadata[{choice_type, id}] || %{"name" => id}
        %{id: id, label: ConceptDisplay.render(template, fields, :default)}
      end)

    [
      %{
        type: "pending",
        id: choice_id,
        scope_type: concept_type,
        scope_id: concept_id,
        name: choice_def["name"] || choice_id,
        count: pending_count,
        options: rendered
      }
    ]
  end
end
