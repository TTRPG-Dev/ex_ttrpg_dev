defmodule ExTTRPGDev.Characters.Progression do
  @moduledoc """
  Pending progression-choice machinery: computing which progression choices
  are pending or available for a character, tracking the choice slots
  unlocked by level, and filtering the valid options for each choice.

  `pending_choices/3` and `compute_pending_choice_slots/2` evaluate
  rule-system-authored expressions (`required_count`, `available_when`,
  `filter.max_level_node`, `module.level_node`). A malformed expression is
  reported as a structured entry in the result's `:errors` list rather than
  raising or silently treating the affected progression as having nothing
  pending — every other, well-formed progression still resolves normally.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.pending_choices/3`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.AppliedConcepts
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.ClassLevels
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.Leveling
  alias ExTTRPGDev.Characters.SubChoices
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.PcAvailability
  alias ExTTRPGDev.RuleSystem.OptionFilter
  alias ExTTRPGDev.RuleSystem.TableRules
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  # Bound to an attribute for use in pattern-match positions; the name is
  # owned by ExTTRPGDev.RuleSystem.Vocabulary.
  @progression_type Vocabulary.progression_type()

  @doc """
  Returns the pending/available progression choices for a character, along
  with any expression-evaluation errors encountered while computing them.

  See `ExTTRPGDev.Characters.pending_choices/3` for documentation.
  """
  def pending_choices(%LoadedSystem{} = system, %Character{} = character, resolved) do
    active = Effects.active_concepts(system, character, resolved)

    {progression_choices, errors} =
      system.concept_metadata
      |> Enum.filter(fn {{type, _id}, _} -> type == @progression_type end)
      |> Enum.reduce({[], []}, fn {{_type, id}, meta}, {choices_acc, errors_acc} ->
        roll = resolve_roll_reference(meta["roll_reference"], id, character, system)
        meta_with_roll = Map.put(meta, "roll", roll)

        {choices, choice_errors} =
          if Map.has_key?(meta, "type") do
            selection_progression_choices(
              id,
              meta_with_roll,
              character.decisions,
              resolved,
              system,
              active,
              character.pending_choice_slots
            )
          else
            progression_choices(id, meta_with_roll, character.decisions, resolved)
          end

        {choices_acc ++ choices, errors_acc ++ choice_errors}
      end)

    context = %{
      decisions: character.decisions,
      concept_metadata: system.concept_metadata,
      level_fields: LoadedSystem.level_fields(system),
      resolved: resolved
    }

    {root_choices, root_errors} = pending_root_choices(character, context)
    {sub_choices, sub_errors} = pending_sub_choices(context)
    {class_choices, class_errors} = pending_additional_class_choices(system, character, context)
    {applied_choices, applied_errors} = pending_applied_choices(system, character, context)
    {granted_choices, granted_errors} = pending_granted_choices(system, character, context)

    errors =
      errors ++ root_errors ++ sub_errors ++ class_errors ++ applied_errors ++ granted_errors

    choices =
      (progression_choices ++
         root_choices ++ sub_choices ++ class_choices ++ applied_choices ++ granted_choices)
      |> Enum.sort_by(& &1.id)

    {:ok, %{choices: choices, errors: errors}}
  end

  @doc """
  Computes the pending selection progression choice slots for a character,
  along with any expression-evaluation errors encountered while computing
  them.

  See `ExTTRPGDev.Characters.compute_pending_choice_slots/2` for documentation.
  """
  def compute_pending_choice_slots(%LoadedSystem{} = system, %Character{} = character) do
    with level_node when not is_nil(level_node) <- system.module.level_node,
         [level_node_key | _] <- Expression.extract_refs(level_node) do
      slots_from_level_node(system, character, level_node_key)
    else
      nil ->
        {:ok, %{slots: [], errors: []}}

      [] ->
        error = %{
          progression_id: nil,
          field: "module.level_node",
          expr: system.module.level_node,
          reason: :no_node_references
        }

        {:ok, %{slots: [], errors: [error]}}
    end
  end

  defp slots_from_level_node(system, character, level_node_key) do
    with {:ok, resolved} <- Effects.resolved_nodes(system, character),
         current_level = trunc(resolved[level_node_key] || 1),
         {:ok, level_resolved} <- resolve_each_level(system, character, current_level) do
      {:ok, slots_by_level(system, character, level_resolved, current_level)}
    end
  end

  # The character's nodes as they resolved at each level up to
  # `current_level`, by level.
  defp resolve_each_level(system, character, current_level) do
    Enum.reduce_while(1..current_level, {:ok, %{}}, fn level, {:ok, acc} ->
      # A class taken later isn't held yet at this level, so its effects
      # mustn't count towards slots earned here.
      at_level = ClassLevels.as_of_level(character, level)

      case Leveling.evaluate_at_level(system, at_level, level) do
        {:ok, resolved} -> {:cont, {:ok, Map.put(acc, level, resolved)}}
        error -> {:halt, error}
      end
    end)
  end

  defp slots_by_level(system, character, level_resolved, current_level) do
    selection_progressions =
      Enum.filter(system.concept_metadata, fn {{type, _id}, meta} ->
        type == @progression_type and
          Map.has_key?(meta, "type") and
          get_in(meta, ["filter", "max_level_node"]) != nil
      end)

    {slots, errors} =
      Enum.reduce(selection_progressions, {[], []}, fn {{_type, id}, meta},
                                                       {slots_acc, errors_acc} ->
        decisions_made = count_progression_decisions(character.decisions, id)
        {slots, slot_errors} = slots_for_progression(id, meta, level_resolved, current_level)

        {slots_acc ++ Enum.drop(slots, decisions_made), errors_acc ++ slot_errors}
      end)

    slots = keep_unknown_fields(slots, character.pending_choice_slots)
    %{slots: slots, errors: Enum.uniq(errors)}
  end

  # Slots are recomputed from scratch, so a slot the character was loaded
  # with keys this version doesn't know (see
  # ExTTRPGDev.Characters.UnknownFields) passes them to the recomputed slot
  # for the same progression and level. Each old slot passes them on once.
  defp keep_unknown_fields(slots, previous) do
    carrying = Enum.filter(previous, &Map.has_key?(&1, :unknown_fields))
    {kept, _unmatched} = Enum.map_reduce(slots, carrying, &carry_unknown_fields/2)
    kept
  end

  defp carry_unknown_fields(slot, carrying) do
    case Enum.split_while(carrying, &(not same_slot?(&1, slot))) do
      {before, [match | rest]} ->
        {Map.put(slot, :unknown_fields, match.unknown_fields), before ++ rest}

      {_all, []} ->
        {slot, carrying}
    end
  end

  defp same_slot?(a, b),
    do: a.progression_id == b.progression_id and a.earned_at_level == b.earned_at_level

  @doc """
  Returns the concept IDs that are valid options for a selection progression.

  See `ExTTRPGDev.Characters.concept_options/4` for documentation.
  """
  def concept_options(
        meta,
        %LoadedSystem{concept_metadata: concept_metadata} = system,
        active,
        resolved
      ) do
    filter = meta["filter"] || %{}
    concept_type = meta["type"]
    level_field = LoadedSystem.level_fields(system)[concept_type]
    level_fn = level_filter(filter, resolved)
    active_in = filter["active_in"]

    concept_metadata
    |> Enum.filter(fn {{type, _id}, concept_meta} ->
      type == concept_type and
        PcAvailability.available?(concept_meta) and
        level_fn.(OptionFilter.level_of(concept_meta, level_field)) and
        passes_active_in_filter?(concept_meta, active_in, active) and
        OptionFilter.field_includes?(concept_meta, filter["field_includes"]) and
        passes_requires?(concept_meta["requires"], resolved)
    end)
    |> Enum.map(fn {{_type, id}, _} -> id end)
    |> Enum.sort()
  end

  @doc """
  Overrides the `max_level_node` binding in `resolved` with `cap`.

  See `ExTTRPGDev.Characters.apply_slot_cap/3` for documentation.
  """
  def apply_slot_cap(resolved, _meta, nil), do: resolved

  def apply_slot_cap(resolved, meta, cap) do
    max_level_node = get_in(meta, ["filter", "max_level_node"])

    case max_level_node && Expression.extract_refs(max_level_node) do
      [node_key | _] -> Map.put(resolved, node_key, cap)
      _ -> resolved
    end
  end

  @doc """
  The single constructor for progression decisions.

  See `ExTTRPGDev.Characters.next_progression_decision/3` for documentation.
  """
  def next_progression_decision(decisions, progression_id, selection) do
    n = count_progression_decisions(decisions, progression_id) + 1

    %Decision{
      scope: Vocabulary.progression_scope(progression_id),
      choice: Vocabulary.progression_choice_id(n),
      selection: selection
    }
  end

  defp slots_for_progression(progression_id, meta, level_resolved, current_level) do
    required_str = meta["required_count"]
    max_level_node = get_in(meta, ["filter", "max_level_node"])
    required_label = {progression_id, "required_count"}
    max_level_label = {progression_id, "filter.max_level_node"}

    Enum.reduce(1..current_level, {[], []}, fn level, {slots_acc, errors_acc} ->
      resolved_at = level_resolved[level]

      {count_at, err1} = eval_int(required_str, resolved_at, required_label)

      {count_at_prev, err2} =
        if level > 1,
          do: eval_int(required_str, level_resolved[level - 1], required_label),
          else: {0, []}

      {max_level_cap, err3} = eval_int(max_level_node, resolved_at, max_level_label)

      new_slots =
        List.duplicate(
          %{progression_id: progression_id, earned_at_level: level, max_level_cap: max_level_cap},
          max(0, count_at - count_at_prev)
        )

      {slots_acc ++ new_slots, errors_acc ++ err1 ++ err2 ++ err3}
    end)
  end

  defp eval_int(expr, resolved, {progression_id, field}) do
    case Expression.evaluate(expr, resolved) do
      {:ok, v} ->
        {trunc(v), []}

      {:error, reason} ->
        error = %{progression_id: progression_id, field: field, expr: expr, reason: reason}
        {0, [error]}
    end
  end

  defp pending_sub_choices(%{decisions: decisions, concept_metadata: concept_metadata} = context) do
    # Each picked concept once: its entries count its picks (answers_left/4).
    decisions
    |> progression_selection_counts(concept_metadata)
    |> Map.keys()
    |> Enum.flat_map(fn {type, id} ->
      (get_in(concept_metadata, [{type, id}, "choices"]) || %{})
      |> Enum.map(&pending_choice_entry(&1, context, {type, id}))
    end)
    |> merge_entries()
  end

  @doc """
  How many more answers sub-choice `choice_id` of concept `scope` takes,
  given the character's `decisions`: one per time the concept was
  selected (more than once only through a progression; see
  `progression_selection_counts/2`), minus the answers already made, never
  below 0. The one count pending choices, table answers and
  `ExTTRPGDev.Characters.resolve_choice/5` all go by.
  """
  @spec answers_left([Decision.t()], map(), {String.t(), String.t()}, String.t()) ::
          non_neg_integer()
  def answers_left(decisions, concept_metadata, scope, choice_id) do
    allowed =
      decisions
      |> progression_selection_counts(concept_metadata)
      |> Map.get(scope, 1)

    made = Enum.count(decisions, &(&1.scope == scope and &1.choice == choice_id))
    max(0, allowed - made)
  end

  @doc """
  How many times each concept has been selected through a
  character_progression, as `%{{type_id, concept_id} => count}`. A concept
  makes its sub-choices once per selection (two feat picks of the same
  feat make its choices twice).
  """
  @spec progression_selection_counts([Decision.t()], map()) :: %{
          {String.t(), String.t()} => pos_integer()
        }
  def progression_selection_counts(decisions, concept_metadata) do
    # The progression's "type" field tells us which concept type was selected.
    progression_type_map =
      concept_metadata
      |> Enum.filter(fn {{type, _id}, meta} ->
        type == @progression_type and Map.has_key?(meta, "type")
      end)
      |> Map.new(fn {{_type, id}, meta} -> {id, meta["type"]} end)

    decisions
    |> Enum.filter(fn d ->
      case d.scope do
        {@progression_type, prog_id} -> Map.has_key?(progression_type_map, prog_id)
        _ -> false
      end
    end)
    |> Enum.reduce(%{}, fn d, acc ->
      {@progression_type, prog_id} = d.scope
      concept_type = Map.fetch!(progression_type_map, prog_id)
      Map.update(acc, {concept_type, d.selection}, 1, &(&1 + 1))
    end)
  end

  # A class taken after the first makes only the sub-choices its multiclass
  # table lists under `choices` (e.g. one skill instead of a first class's
  # two), each once. Choices granting inventory are starting equipment,
  # which a multiclassed class doesn't get. A class also picked through a
  # progression makes its choices there, once per pick.
  defp pending_additional_class_choices(system, character, context) do
    picked = progression_selection_counts(character.decisions, system.concept_metadata)

    system
    |> ClassLevels.additional_classes(character)
    |> Enum.reject(&Map.has_key?(picked, &1))
    |> Enum.flat_map(fn {type, id} ->
      meta = Map.get(system.concept_metadata, {type, id}, %{})
      allowed = get_in(meta, [Vocabulary.multiclass_key(), "choices"]) || []

      meta
      |> Map.get("choices", %{})
      |> Enum.filter(fn {choice_id, choice_def} ->
        choice_id in allowed and choice_def["grants_to"] != "inventory"
      end)
      |> Enum.map(&pending_choice_entry(&1, context, {type, id}))
    end)
    |> merge_entries()
  end

  # An applied concept's choices, made once per application. Inventory
  # grants are left out: applying a state grants no items. A concept also
  # picked through a progression makes its choices there (the load refuses
  # selecting an appliable concept that way, so this is only for symmetry).
  defp pending_applied_choices(system, character, context) do
    picked = progression_selection_counts(character.decisions, system.concept_metadata)

    system
    |> AppliedConcepts.active_keys(character)
    |> Enum.reject(&Map.has_key?(picked, &1))
    |> Enum.flat_map(fn key ->
      system.concept_metadata
      |> Map.get(key, %{})
      |> Map.get("choices", %{})
      |> Enum.reject(fn {_choice_id, choice_def} -> choice_def["grants_to"] == "inventory" end)
      |> Enum.map(&pending_choice_entry(&1, context, key))
    end)
    |> merge_entries()
  end

  # The choices of the character's root decisions (its building choices,
  # or a creature and its decisions) and of the concepts their answers
  # select, each made once (active_concepts/2), inventory grants included:
  # a root concept's starting equipment is its own. A concept also picked
  # through a progression makes its choices there, once per pick.
  defp pending_root_choices(character, context) do
    picked = progression_selection_counts(character.decisions, context.concept_metadata)

    character.decisions
    |> Effects.active_concepts(context.concept_metadata)
    |> Enum.reject(&Map.has_key?(picked, &1))
    |> Enum.sort()
    |> Enum.flat_map(fn key ->
      context.concept_metadata
      |> Map.get(key, %{})
      |> Map.get("choices", %{})
      |> Enum.map(&pending_choice_entry(&1, context, key))
    end)
    |> merge_entries()
  end

  # The choices of a concept the character has through a grant that holds,
  # and of what those choices select, each made once. Inventory grants are
  # left out: a grant gives no items. A concept also picked through a
  # progression makes its choices there, once per pick.
  defp pending_granted_choices(system, character, context) do
    picked = progression_selection_counts(character.decisions, system.concept_metadata)

    rooted = Effects.active_concepts(character.decisions, context.concept_metadata)

    system
    |> Effects.granted_concepts(character, context.resolved)
    |> Enum.reject(&(Map.has_key?(picked, &1) or MapSet.member?(rooted, &1)))
    |> Enum.sort()
    |> Enum.flat_map(fn key ->
      system.concept_metadata
      |> Map.get(key, %{})
      |> Map.get("choices", %{})
      |> Enum.reject(fn {_choice_id, choice_def} -> choice_def["grants_to"] == "inventory" end)
      |> Enum.map(&pending_choice_entry(&1, context, key))
    end)
    |> merge_entries()
  end

  defp merge_entries(results) do
    {entries, errors} = Enum.unzip(results)
    {List.flatten(entries), List.flatten(errors)}
  end

  # Returns `{entries, errors}`: no entry once the choice is fully made,
  # and the gate errors met listing its options otherwise.
  defp pending_choice_entry({choice_id, choice_def}, context, {type, id} = scope) do
    pending_count = answers_left(context.decisions, context.concept_metadata, scope, choice_id)

    if pending_count > 0 do
      # The same rule valid_sub_choices/4 applies when the choice is
      # answered, so random resolution never picks an option it refuses.
      {options, gate_errors} = SubChoices.valid(context, scope, choice_def)

      entry = %{
        type: :pending,
        id: choice_id,
        scope_type: type,
        scope_id: id,
        name: choice_def["name"] || choice_id,
        count: pending_count,
        earned_at_level: nil,
        options: options
      }

      {[put_table(entry, choice_def)], Enum.map(gate_errors, &gate_error(&1, scope, choice_id))}
    else
      {[], []}
    end
  end

  defp gate_error(%{option: option, expr: expr, reason: reason}, scope, choice_id) do
    %{
      scope: scope,
      choice_id: choice_id,
      field: Vocabulary.option_available_when_key(),
      option: option,
      expr: expr,
      reason: reason
    }
  end

  # A table choice is answered with Characters.resolve_table_choice/5, so
  # its entry says which table and whether the player may write their own.
  defp put_table(entry, choice_def) do
    if TableRules.table_choice?(choice_def) do
      Map.merge(entry, %{
        table: choice_def["table"],
        allow_custom_text: choice_def["allow_custom_text"] == true
      })
    else
      entry
    end
  end

  defp selection_progression_choices(
         id,
         %{"required_count" => required_str} = meta,
         decisions,
         resolved,
         system,
         active,
         pending_choice_slots
       ) do
    case Expression.evaluate(required_str, resolved) do
      {:ok, required} ->
        made = count_progression_decisions(decisions, id)
        pending_count = max(0, trunc(required) - made)

        if pending_count > 0 do
          entry =
            selection_progression_entry(
              id,
              meta,
              decisions,
              resolved,
              system,
              active,
              pending_choice_slots,
              pending_count
            )

          {[entry], []}
        else
          {[], []}
        end

      {:error, reason} ->
        {[], [required_count_error(id, required_str, reason)]}
    end
  end

  defp selection_progression_choices(
         _id,
         _meta,
         _decisions,
         _resolved,
         _system,
         _active,
         _pending_choice_slots
       ),
       do: {[], []}

  defp selection_progression_entry(
         id,
         meta,
         decisions,
         resolved,
         system,
         active,
         pending_choice_slots,
         pending_count
       ) do
    already_selected =
      decisions
      |> Enum.filter(fn d -> d.scope == {@progression_type, id} end)
      |> MapSet.new(& &1.selection)

    {max_level_cap, earned_at_level} = find_next_slot(pending_choice_slots, id)
    capped_resolved = apply_slot_cap(resolved, meta, max_level_cap)

    options =
      concept_options(meta, system, active, capped_resolved)
      |> Enum.reject(&MapSet.member?(already_selected, &1))

    %{
      type: :pending,
      id: id,
      name: meta["name"] || id,
      count: pending_count,
      effect_target: nil,
      roll: nil,
      earned_at_level: earned_at_level,
      options: options
    }
  end

  defp required_count_error(id, expr, reason),
    do: %{progression_id: id, field: "required_count", expr: expr, reason: reason}

  defp available_when_error(id, expr, reason),
    do: %{progression_id: id, field: "available_when", expr: expr, reason: reason}

  defp passes_requires?(nil, _resolved), do: true

  defp passes_requires?(requires, resolved) do
    Enum.all?(requires, fn %{"node" => node, "min" => min} ->
      case Expression.evaluate(node, resolved) do
        {:ok, val} -> val >= min
        _ -> false
      end
    end)
  end

  defp passes_active_in_filter?(_meta, nil, _active), do: true

  defp passes_active_in_filter?(meta, %{"field" => field, "type" => type}, active) do
    Enum.any?(meta[field] || [], fn id -> MapSet.member?(active, {type, id}) end)
  end

  defp level_filter(%{"level" => exact_level}, _resolved) do
    fn level -> level == exact_level end
  end

  defp level_filter(%{"min_level" => min, "max_level_node" => max_node}, resolved) do
    max_level =
      case Expression.evaluate(max_node, resolved) do
        {:ok, val} -> trunc(val)
        _ -> 0
      end

    fn level -> level >= min and level <= max_level end
  end

  defp level_filter(_filter, _resolved), do: fn _level -> true end

  defp find_next_slot(pending_choice_slots, progression_id) do
    case Enum.find(pending_choice_slots, &(&1.progression_id == progression_id)) do
      %{max_level_cap: cap, earned_at_level: level} -> {cap, level}
      nil -> {nil, nil}
    end
  end

  defp progression_choices(id, %{"required_count" => required_str} = meta, decisions, resolved) do
    case Expression.evaluate(required_str, resolved) do
      {:ok, required} ->
        made = count_progression_decisions(decisions, id)
        pending_count = max(0, trunc(required) - made)

        if pending_count > 0 do
          entry = %{
            type: :pending,
            id: id,
            name: meta["name"] || id,
            count: pending_count,
            effect_target: meta["effect_target"],
            roll: meta["roll"]
          }

          {[entry], []}
        else
          {[], []}
        end

      {:error, reason} ->
        {[], [required_count_error(id, required_str, reason)]}
    end
  end

  defp progression_choices(id, %{"available_when" => available_str} = meta, _decisions, resolved) do
    case Expression.evaluate(available_str, resolved) do
      {:ok, val} when val not in [0, false, nil] ->
        entry = %{
          type: :available,
          id: id,
          name: meta["name"] || id,
          effect_target: meta["effect_target"],
          roll: meta["roll"]
        }

        {[entry], []}

      {:ok, _falsy} ->
        {[], []}

      {:error, reason} ->
        {[], [available_when_error(id, available_str, reason)]}
    end
  end

  defp progression_choices(_id, _meta, _decisions, _resolved), do: {[], []}

  defp count_progression_decisions(decisions, progression_id) do
    Enum.count(decisions, fn
      %Decision{scope: {@progression_type, ^progression_id}} -> true
      _ -> false
    end)
  end

  defp resolve_roll_reference(nil, _progression_id, _character, _system), do: nil

  defp resolve_roll_reference(roll_reference, progression_id, character, system) do
    case String.split(roll_reference, ".", parts: 2) do
      [type_id, field] ->
        case referenced_concept(type_id, progression_id, character, system) do
          nil -> nil
          concept_id -> get_in(system.concept_metadata, [{type_id, concept_id}, field])
        end

      _ ->
        nil
    end
  end

  # The concept of `type_id` a roll reference reads: the applied root
  # decision of that type (an attributed concept's fields don't apply). For the class concept type with class levels, it's the class
  # that gained the level the next decision is for, taking the
  # progression's decisions as one per level after the first (decision n is
  # for level n + 1), as a per-level hit point roll is.
  defp referenced_concept(type_id, progression_id, character, system) do
    if type_id == ClassLevels.class_type(system) do
      level = count_progression_decisions(character.decisions, progression_id) + 2
      ClassLevels.class_at_level(system, character, level)
    else
      Enum.find_value(character.decisions, fn
        %Decision{scope: nil, choice: ^type_id, selection: concept_id, apply: true} -> concept_id
        _ -> nil
      end)
    end
  end
end
