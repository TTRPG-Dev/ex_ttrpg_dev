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
  alias ExTTRPGDev.RuleSystem.TableRules
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @progression_type Vocabulary.progression_type()

  @doc """
  Returns the set of active `{type_id, concept_id}` pairs for a character.

  See `ExTTRPGDev.Characters.active_concepts/2` for documentation.
  """
  def active_concepts(%LoadedSystem{} = system, %Character{} = character) do
    base = active_concepts(character.decisions, system.concept_metadata)

    system
    |> ClassLevels.additional_classes(character)
    |> Kernel.++(AppliedConcepts.active_keys(system, character))
    |> Enum.reduce(base, fn key, acc ->
      collect_active_concepts(key, character.decisions, system.concept_metadata, acc)
    end)
  end

  def active_concepts(decisions, concept_metadata) do
    decisions
    |> Enum.filter(&match?(%Decision{scope: nil, apply: true}, &1))
    |> Enum.reduce(MapSet.new(), fn %{choice: type, selection: id}, acc ->
      collect_active_concepts({type, id}, decisions, concept_metadata, acc)
    end)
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
  # The concepts the character has (see has_concept?/3).
  def held_concepts(%LoadedSystem{} = system, %Character{} = character),
    do: held_concepts(system, character, active_concepts(system, character))

  # The active concepts plus those picked through a progression, each with
  # the concepts its own decided choices select. Progression picks aren't
  # active (their contributes don't apply), but they're still the
  # character's.
  defp held_concepts(system, character, active) do
    character.decisions
    |> Progression.progression_selection_counts(system.concept_metadata)
    |> Map.keys()
    |> Enum.reduce(active, fn key, acc ->
      collect_active_concepts(key, character.decisions, system.concept_metadata, acc)
    end)
  end

  @doc """
  Returns the combined effects list for a character against a system.

  See `ExTTRPGDev.Characters.active_effects/2` for documentation.
  """
  def active_effects(%LoadedSystem{} = system, %Character{} = character) do
    active = active_concepts(system, character)

    held = held_concepts(system, character, active)

    decision_effects =
      character.decisions
      |> Enum.filter(&answer_counts?(&1.scope, held))
      |> effects_from_decisions(system.concept_metadata)

    applies? = ClassLevels.class_role_filter(system, character)

    system.effects
    |> Enum.filter(fn
      %Effect{source: {type, id}} = e -> MapSet.member?(active, {type, id}) and applies?.(e)
      %Effect{source: {type, id, _}} = e -> MapSet.member?(active, {type, id}) and applies?.(e)
      _ -> false
    end)
    |> Kernel.++(decision_effects)
    |> Kernel.++(inventory_effects(system, character.inventory))
    |> Kernel.++(ClassLevels.level_effects(system, character))
    |> Kernel.++(Resources.usage_effects(system, character))
    |> Kernel.++(AppliedConcepts.level_effects(system, character))
    |> Kernel.++(character.effects)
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
    effects = active_effects(system, character)
    resolved = Evaluator.evaluate!(system, character.generated_values, effects)

    case Resources.moved_maxes(character, resolved) do
      moved when moved == %{} ->
        {effects, resolved}

      moved ->
        effects =
          (effects -- Resources.usage_effects(system, character)) ++
            Resources.usage_effects(system, character, moved)

        {effects, Evaluator.evaluate!(system, character.generated_values, effects)}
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
    Enum.flat_map(inventory, fn %InventoryItem{} = item ->
      system.effects
      |> Enum.filter(fn
        %Effect{source: {type, id}} -> type == item.concept_type and id == item.concept_id
        _ -> false
      end)
      |> Enum.map(fn %Effect{} = effect -> %{effect | item_fields: item.fields} end)
    end)
  end
end
