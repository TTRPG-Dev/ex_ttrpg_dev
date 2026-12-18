defmodule ExTTRPGDev.Characters.Choices do
  @moduledoc """
  Answering a choice on a character that's already been made: a concept's
  sub-choice, or a character building choice it's missing.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.resolve_choice/5`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.{Advancement, Character, Decision, Effects, Generation, Progression}
  alias ExTTRPGDev.RuleSystem.InstanceRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The system's character building choices the character has no root
  decision for.

  See `ExTTRPGDev.Characters.missing_building_choices/2` for documentation.
  """
  def missing_building_choices(%LoadedSystem{} = system, %Character{} = character) do
    if instantiated?(system, character) do
      []
    else
      made = MapSet.new(for %Decision{scope: nil, choice: type} <- character.decisions, do: type)

      Enum.reject(
        system.module.character_building_choices,
        &MapSet.member?(made, &1.concept_type)
      )
    end
  end

  @doc """
  Answers a choice with `decision`, the answer as it's recorded: its
  `scope`, `choice` and `selection`.

  See `ExTTRPGDev.Characters.resolve_choice/5` for documentation.
  """
  def resolve_choice(
        %LoadedSystem{} = system,
        %Character{} = character,
        %Decision{scope: nil} = decision
      ) do
    with :ok <- check_missing(system, character, decision.choice),
         :ok <- check_offered(system, decision.choice, decision.selection),
         {:ok, updated, inventory_errors} <- record(system, character, decision),
         {:ok, %{slots: slots}} <- Progression.compute_pending_choice_slots(system, updated) do
      {:ok, %{updated | pending_choice_slots: slots}, inventory_errors}
    end
  end

  def resolve_choice(%LoadedSystem{} = system, %Character{} = character, %Decision{} = decision) do
    %Decision{scope: scope, choice: choice_id, selection: selection} = decision

    with {:ok, choice_def} <- fetch_choice(system, scope, choice_id),
         :ok <- check_held(system, character, scope),
         :ok <- check_answers_left(system, character, scope, choice_id),
         {:ok, valid} <- Advancement.valid_sub_choices(system, scope, choice_def, character),
         :ok <- check_valid(selection, valid) do
      record(system, character, decision)
    end
  end

  # The decision, and the item it grants for a choice with
  # `grants_to = "inventory"`. A character's inventory is built from its
  # decisions when it's made, so a choice answered later would otherwise
  # grant nothing. A malformed item spec is the system's, reported rather
  # than refused, as building reports it.
  defp record(system, character, decision) do
    {:ok, %{items: items, errors: errors}} =
      Character.inventory_from_decisions([decision], system)

    {:ok,
     %{
       character
       | decisions: character.decisions ++ [decision],
         inventory: character.inventory ++ items
     }, errors}
  end

  defp fetch_choice(system, {type, id} = scope, choice_id) do
    case get_in(system.concept_metadata, [{type, id}, "choices", choice_id]) do
      nil -> {:error, {:unknown_choice, scope, choice_id}}
      choice_def -> {:ok, choice_def}
    end
  end

  defp check_held(system, character, scope) do
    if Effects.has_concept?(system, character, scope),
      do: :ok,
      else: {:error, {:concept_not_held, scope}}
  end

  # A concept's choice is answered once per time the concept was
  # selected (a feat picked twice through a progression asks its choices
  # twice), as pending_choices/3 counts it and table answers check it.
  defp check_answers_left(system, character, scope, choice_id) do
    allowed =
      character.decisions
      |> Progression.progression_selection_counts(system.concept_metadata)
      |> Map.get(scope, 1)

    made = Enum.count(character.decisions, &(&1.scope == scope and &1.choice == choice_id))

    if made < allowed, do: :ok, else: {:error, {:choice_already_made, choice_id}}
  end

  defp check_valid(selection, valid) do
    if selection in valid, do: :ok, else: {:error, {:invalid_selection, selection}}
  end

  defp check_missing(system, character, type) do
    cond do
      not building_choice?(system, type) ->
        {:error, {:not_a_building_choice, type}}

      instantiated?(system, character) ->
        {:error, {:instantiated, type}}

      Enum.any?(missing_building_choices(system, character), &(&1.concept_type == type)) ->
        :ok

      true ->
        {:error, {:building_choice_made, type}}
    end
  end

  # The builder offers a building choice's root concepts (see
  # `ExTTRPGDev.Characters.root_concept_ids/2`).
  defp check_offered(system, type, selection) do
    if selection in Generation.root_concept_ids(system.concept_metadata, type),
      do: :ok,
      else: {:error, {:not_a_building_option, type, selection}}
  end

  # Instantiation makes the concept itself the first root decision (see
  # ExTTRPGDev.Characters.instantiate/3); building makes only building
  # choices' root decisions. So the first root decision tells them apart.
  # Looking for any root decision selecting an instantiable concept would
  # also catch a built character whose race has fixed_values (nothing keeps
  # those out of the builder's options) and hide all its missing building
  # choices.
  defp instantiated?(system, character) do
    case Enum.find(character.decisions, &(&1.scope == nil)) do
      %Decision{choice: type, selection: id} when is_binary(id) ->
        not building_choice?(system, type) and instantiable?(system, {type, id})

      _ ->
        false
    end
  end

  defp building_choice?(system, type),
    do: Enum.any?(system.module.character_building_choices, &(&1.concept_type == type))

  defp instantiable?(system, key) do
    case system.concept_metadata[key] do
      nil -> false
      meta -> InstanceRules.instantiable?(meta)
    end
  end
end
