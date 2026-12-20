defmodule ExTTRPGDev.Characters.Effects do
  @moduledoc """
  Effect aggregation for characters: deriving the active concept set from a
  character's decisions, collecting the effects those concepts (plus
  inventory and the character's own effects) contribute, and evaluating the
  system DAG against them.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.resolved_state/2`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.AppliedConcepts
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.ClassLevels
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.Characters.Progression
  alias ExTTRPGDev.Characters.Resources
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.Evaluator
  alias ExTTRPGDev.RuleSystem.GrantRules
  alias ExTTRPGDev.RuleSystem.TableRules
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @progression_type Vocabulary.progression_type()

  @doc """
  Returns the set of active `{type_id, concept_id}` pairs for a character.

  See `ExTTRPGDev.Characters.active_concepts/2` for documentation.
  """
  def active_concepts(%LoadedSystem{} = system, %Character{} = character) do
    gates = gated_concepts(system, character)

    if Enum.all?(gates, &match?({_key, :always}, &1)),
      do: gates |> Map.keys() |> MapSet.new(),
      else: open_concepts(gates, resolved_or_empty(system, character))
  end

  def active_concepts(decisions, concept_metadata) do
    decisions
    |> Enum.filter(&match?(%Decision{scope: nil, apply: true}, &1))
    |> Enum.reduce(MapSet.new(), fn %{choice: type, selection: id}, acc ->
      collect_active_concepts({type, id}, decisions, concept_metadata, acc)
    end)
  end

  @doc """
  As `active_concepts/2`, with the character's resolved nodes (from
  `resolved_state/2`) to tell which grants hold.
  """
  def active_concepts(%LoadedSystem{} = system, %Character{} = character, resolved),
    do: system |> gated_concepts(character) |> open_concepts(resolved)

  @doc false
  # The concepts the character has only through grants (see
  # GrantRules) that hold in `resolved`, and the concepts those reach
  # through their choices.
  def granted_concepts(%LoadedSystem{} = system, %Character{} = character, resolved) do
    for {key, gate} <- gated_concepts(system, character),
        gate != :always,
        open?(gate, resolved),
        into: MapSet.new(),
        do: key
  end

  @doc false
  # The concepts the character could have only through grants, whether or
  # not they hold. A concept it also has another way (picked through a
  # progression, or attributed to it) isn't one: its answers belong to
  # that way too.
  def grant_only_concepts(%LoadedSystem{} = system, %Character{} = character) do
    other_ways =
      MapSet.union(
        picked_concepts(system, character),
        attributed_concepts(character.decisions, system.concept_metadata)
      )

    for {key, gate} <- gated_concepts(system, character),
        gate != :always,
        not MapSet.member?(other_ways, key),
        into: MapSet.new(),
        do: key
  end

  # A character that doesn't evaluate has no grant that holds, rather
  # than making every reader of its concepts raise.
  defp resolved_or_empty(system, character) do
    case resolved_nodes(system, character) do
      {:ok, resolved} -> resolved
      {:error, _reason} -> %{}
    end
  end

  defp open_concepts(gates, resolved) do
    for {key, gate} <- gates, open?(gate, resolved), into: MapSet.new(), do: key
  end

  defp open?(:always, _resolved), do: true
  defp open?(gate, resolved), do: Evaluator.gate_open?(MapSet.to_list(gate), resolved)

  # Every concept the character could have, each with what it is had
  # through: `:always` for one chosen (or reached through the choices of
  # one chosen), a class taken by multiclassing, or one applied; or the
  # `granted` nodes it is had through, one of which must hold. A granted
  # concept is had through its own node, and a concept its choices select
  # through the granting concept's. A concept reached both ways is had
  # through all of them, and `:always` wins.
  defp gated_concepts(system, character) do
    roots =
      for(
        %Decision{scope: nil, apply: true, choice: type, selection: id} <- character.decisions,
        do: {type, id}
      ) ++
        ClassLevels.additional_classes(system, character) ++
        AppliedConcepts.active_keys(system, character)

    content = %{concept_metadata: system.concept_metadata, item_types: item_types(system)}

    roots
    |> Enum.map(&{&1, :always})
    |> gate_walk(character.decisions, content, %{})
  end

  # A granted item is carried (Characters.GrantedItems), never active.
  defp item_types(%LoadedSystem{inventory_rules: %{types: types}}), do: Map.keys(types)
  defp item_types(_system), do: []

  defp gate_walk([], _decisions, _content, gates), do: gates

  defp gate_walk([{key, gate} | rest], decisions, content, gates) do
    %{concept_metadata: concept_metadata, item_types: item_types} = content

    case widen(Map.get(gates, key), gate) do
      :unchanged ->
        gate_walk(rest, decisions, content, gates)

      {:changed, gate} ->
        chosen =
          for selected <- selected_concepts(key, decisions, concept_metadata),
              do: {selected, gate}

        granted =
          for %{type: type, id: id} <- GrantRules.grants(Map.get(concept_metadata, key, %{})),
              type not in item_types,
              Map.has_key?(concept_metadata, {type, id}),
              do: {{type, id}, MapSet.new([GrantRules.granted_key({type, id})])}

        gate_walk(chosen ++ granted ++ rest, decisions, content, Map.put(gates, key, gate))
    end
  end

  defp widen(nil, gate), do: {:changed, gate}
  defp widen(:always, _gate), do: :unchanged
  defp widen(_known, :always), do: {:changed, :always}

  defp widen(known, gate) do
    merged = MapSet.union(known, gate)
    if MapSet.equal?(merged, known), do: :unchanged, else: {:changed, merged}
  end

  @doc """
  Returns the `{type_id, concept_id}` pairs attributed to a character but
  not applied.

  See `ExTTRPGDev.Characters.attributed_concepts/2` for documentation.
  """
  def attributed_concepts(%LoadedSystem{} = system, %Character{} = character),
    do:
      attributed_concepts(
        character.decisions,
        system.concept_metadata,
        active_concepts(system, character)
      )

  def attributed_concepts(decisions, concept_metadata),
    do:
      attributed_concepts(
        decisions,
        concept_metadata,
        active_concepts(decisions, concept_metadata)
      )

  # The walk from the unapplied root decisions, starting from the active
  # set so an active concept (and what its choices reach) is skipped, then
  # leaving the active set out.
  defp attributed_concepts(decisions, concept_metadata, active) do
    decisions
    |> Enum.filter(&match?(%Decision{scope: nil, apply: false}, &1))
    |> Enum.reduce(active, fn %{choice: type, selection: id}, acc ->
      collect_active_concepts({type, id}, decisions, concept_metadata, acc)
    end)
    |> MapSet.difference(active)
  end

  @doc """
  Whether a character has a concept.

  See `ExTTRPGDev.Characters.has_concept?/3` for documentation.
  """
  def has_concept?(%LoadedSystem{} = system, %Character{} = character, {_type, _id} = key) do
    system
    |> held_concepts(character)
    |> MapSet.member?(key)
  end

  @doc false
  # The concepts the character has (see has_concept?/3), granted ones only
  # while their grants hold.
  def held_concepts(%LoadedSystem{} = system, %Character{} = character),
    do: with_picks(system, character, active_concepts(system, character))

  @doc """
  The concepts the character has, as `has_concept?/3` tells, given its
  resolved nodes.

  See `ExTTRPGDev.Characters.held_concepts/3` for documentation.
  """
  def held_concepts(%LoadedSystem{} = system, %Character{} = character, resolved),
    do: with_picks(system, character, active_concepts(system, character, resolved))

  # The active concepts plus those picked through a progression, each with
  # the concepts its own decided choices select. Progression picks aren't
  # active (their contributes don't apply), but they're still the
  # character's.
  defp with_picks(system, character, active),
    do: MapSet.union(active, picked_concepts(system, character))

  # The concepts picked through a progression, with those their decided
  # choices select.
  defp picked_concepts(system, character) do
    character.decisions
    |> Progression.progression_selection_counts(system.concept_metadata)
    |> Map.keys()
    |> Enum.reduce(MapSet.new(), fn key, acc ->
      collect_active_concepts(key, character.decisions, system.concept_metadata, acc)
    end)
  end

  @doc """
  Returns the combined effects list for a character against a system.

  See `ExTTRPGDev.Characters.active_effects/2` for documentation.
  """
  def active_effects(%LoadedSystem{} = system, %Character{} = character) do
    gates = gated_concepts(system, character)

    # Every concept whose grants might hold: which do is only known once
    # the character is evaluated, so what they bring is gated on it.
    picked = picked_concepts(system, character)
    held = MapSet.union(MapSet.new(Map.keys(gates)), picked)
    gate = &gate_for(gates, &1)

    # An answer under a concept picked through a progression counts with
    # the pick, whether or not a grant of the same concept holds.
    answer_gate = &if(MapSet.member?(picked, &1), do: [], else: gate.(&1))

    decision_effects =
      character.decisions
      |> Enum.filter(&answer_counts?(&1.scope, held))
      |> effects_from_decisions(system.concept_metadata)

    applies? = ClassLevels.class_role_filter(system, character)

    system.effects
    |> Enum.filter(fn %Effect{source: source} = e ->
      Map.has_key?(gates, source_key(source)) and applies?.(e)
    end)
    |> Kernel.++(grant_effects(system.concept_metadata, gates))
    |> Enum.map(&%{&1 | gate: gate.(source_key(&1.source))})
    |> Kernel.++(Enum.map(decision_effects, &%{&1 | gate: answer_gate.(&1.source)}))
    |> Kernel.++(inventory_effects(system, character.inventory))
    |> Kernel.++(ClassLevels.level_effects(system, character))
    |> Kernel.++(Resources.usage_effects(system, character))
    |> Kernel.++(AppliedConcepts.level_effects(system, character))
    |> Kernel.++(character.effects)
  end

  defp source_key({type, id}), do: {type, id}
  defp source_key({type, id, _field}), do: {type, id}
  defp source_key(_source), do: nil

  defp gate_for(gates, key) do
    case Map.get(gates, key) do
      %MapSet{} = gate -> gate |> MapSet.to_list() |> Enum.sort()
      _ -> []
    end
  end

  # A grant contributes 1 to its concept's `granted` node while its `when`
  # holds, from the granting concept, so it's gated like the rest of what
  # that concept brings.
  defp grant_effects(concept_metadata, gates) do
    for {key, _gate} <- gates,
        %{type: type, id: id, when: condition} <-
          GrantRules.grants(Map.get(concept_metadata, key, %{})),
        Map.has_key?(concept_metadata, {type, id}),
        do: %Effect{
          source: key,
          target: GrantRules.granted_key({type, id}),
          value: 1,
          when: condition
        }
  end

  @doc """
  Computes the character's active effects and evaluates the full system DAG against them.

  See `ExTTRPGDev.Characters.resolved_state/2` for documentation.
  """
  # Usage a resource keeps against a moved max (see
  # Resources.usage_effects/3) needs the max, which the evaluation
  # resolves, so the character is evaluated a second time with that usage
  # counted against it. Only a character whose kept usage was recorded
  # against a different max pays for it. A max that reads a kept
  # resource's current value is resolved from the first evaluation.
  def resolved_state(%LoadedSystem{} = system, %Character{} = character) do
    with {:error, reason} <- evaluate(system, character),
         do: {:error, {:evaluation_failed, reason}}
  end

  @doc """
  As `resolved_state/2`, raising when the character can't be evaluated.

  See `ExTTRPGDev.Characters.resolved_state!/2` for documentation.
  """
  def resolved_state!(%LoadedSystem{} = system, %Character{} = character) do
    case resolved_state(system, character) do
      {:ok, state} -> state
      {:error, {:evaluation_failed, reason}} -> raise "Evaluation failed: #{inspect(reason)}"
    end
  end

  @doc false
  # resolved_state/2's resolved nodes alone, for a caller that doesn't
  # need the effects.
  def resolved_nodes(%LoadedSystem{} = system, %Character{} = character) do
    with {:ok, {_effects, resolved}} <- resolved_state(system, character),
         do: {:ok, resolved}
  end

  defp evaluate(system, character) do
    effects = active_effects(system, character)

    with {:ok, resolved} <- Evaluator.evaluate(system, character.generated_values, effects),
         do: recount_kept_usage(system, character, {effects, resolved})
  end

  defp recount_kept_usage(system, character, {effects, resolved}) do
    case Resources.moved_maxes(character, resolved) do
      moved when moved == %{} ->
        {:ok, {effects, resolved}}

      moved ->
        effects =
          (effects -- Resources.usage_effects(system, character)) ++
            Resources.usage_effects(system, character, moved)

        with {:ok, resolved} <- Evaluator.evaluate(system, character.generated_values, effects),
             do: {:ok, {effects, resolved}}
    end
  end

  # An answer to a concept's choice counts while the character has the
  # concept. Removing an applied concept deletes the answers under it (see
  # AppliedConcepts), but answers for a concept the character doesn't have
  # can still turn up in older or hand-built data, and mustn't contribute.
  # Root decisions and progression scopes always count.
  defp answer_counts?(nil, _held), do: true
  defp answer_counts?({@progression_type, _id}, _held), do: true
  defp answer_counts?(scope, held), do: MapSet.member?(held, scope)

  # A concept already collected has had its choices followed, so it's
  # skipped. Otherwise a choice that leads back to a concept already on
  # the path (a feat whose choice selects itself) would recurse forever.
  defp collect_active_concepts({_type, _id} = key, decisions, concept_metadata, acc) do
    if MapSet.member?(acc, key),
      do: acc,
      else: collect_choices(key, decisions, concept_metadata, MapSet.put(acc, key))
  end

  defp collect_choices(key, decisions, concept_metadata, acc) do
    key
    |> selected_concepts(decisions, concept_metadata)
    |> Enum.reduce(acc, &collect_active_concepts(&1, decisions, concept_metadata, &2))
  end

  # The concepts the answers to a concept's choices select. Items granted
  # to the inventory aren't among them.
  defp selected_concepts(key, decisions, concept_metadata) do
    choices = concept_metadata |> Map.get(key, %{}) |> Map.get("choices", %{})

    for {choice_id, choice_def} <- choices,
        choice_def["grants_to"] != "inventory",
        decision = Enum.find(decisions, &(&1.scope == key and &1.choice == choice_id)),
        decision != nil,
        selected = TableRules.selected_concept(choice_def, decision.selection, concept_metadata),
        selected != nil,
        do: selected
  end

  defp effects_from_decisions(decisions, concept_metadata) do
    Enum.flat_map(decisions, fn
      %Decision{scope: {type, id}, choice: choice_id, selection: selected} ->
        choice_def =
          concept_metadata
          |> Map.get({type, id}, %{})
          |> Map.get("choices", %{})
          |> Map.get(choice_id, %{})

        case choice_def do
          %{
            "contributes_field" => field,
            "contributes_value" => value,
            "type" => target_type
          } ->
            [%Effect{source: {type, id}, target: {target_type, selected, field}, value: value}]

          _ ->
            []
        end

      _ ->
        []
    end)
  end

  defp inventory_effects(%LoadedSystem{} = system, inventory) do
    inventory
    |> Enum.filter(&InventoryItem.in_effect?(&1, system))
    |> Enum.flat_map(fn %InventoryItem{} = item ->
      system.effects
      |> Enum.filter(fn
        %Effect{source: {type, id}} -> type == item.concept_type and id == item.concept_id
        _ -> false
      end)
      |> Enum.map(fn %Effect{} = effect ->
        %{effect | item_fields: InventoryItem.fields(item, system.inventory_rules)}
      end)
    end)
  end
end
