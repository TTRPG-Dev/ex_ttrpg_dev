defmodule ExTTRPGDev.Characters.Generation do
  @moduledoc """
  Random character generation: rolling a character's generated values,
  picking a random root concept for each of the system's character-building
  choices, and making the sub-choices each selection declares, each from the
  options valid for the character built so far.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.random_decisions/1`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.Advancement
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.RuleSystem.{Dice, PcAvailability, TableRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  Generates a random character for a system.

  See `ExTTRPGDev.Characters.random_character!/1` for documentation.
  """
  def random_character!(%LoadedSystem{} = system) do
    base = Character.gen_character!(system)

    roots =
      Enum.map(system.module.character_building_choices, fn %{concept_type: type_id} ->
        selected_id = Enum.random(root_concept_ids(system.concept_metadata, type_id))
        %Decision{scope: nil, choice: type_id, selection: selected_id}
      end)

    # Every root is chosen before any sub-choice, so the roots' fixed
    # grants (a background's skills) are known when a sub-choice's options
    # are filtered.
    character = %{base | decisions: roots}
    queue = Enum.map(roots, &{&1.choice, &1.selection})

    character =
      system
      |> decide_sub_choices(character, queue)
      |> then(&decide_granted_choices(system, &1, %{}))

    case Character.inventory_from_decisions(character.decisions, system) do
      {:ok, %{items: items, errors: []}} ->
        %{character | inventory: items}

      {:ok, %{errors: errors}} ->
        raise "invalid starting-equipment spec(s): #{inspect(errors)}"
    end
  end

  @doc """
  Generates a random decision list for a system.

  See `ExTTRPGDev.Characters.random_decisions/1` for documentation.
  """
  def random_decisions(%LoadedSystem{} = system), do: random_character!(system).decisions

  @doc """
  Returns the IDs of root (non-sub) concepts of `type_id` from `concept_metadata`.

  See `ExTTRPGDev.Characters.root_concept_ids/2` for documentation.
  """
  def root_concept_ids(concept_metadata, type_id) do
    all_ids =
      concept_metadata
      |> Enum.filter(fn {{t, _}, meta} -> t == type_id and PcAvailability.available?(meta) end)
      |> Enum.map(fn {{_, id}, _} -> id end)

    sub_ids =
      concept_metadata
      |> Enum.flat_map(fn {_, meta} -> sub_option_ids(meta, type_id) end)
      |> MapSet.new()

    Enum.reject(all_ids, &MapSet.member?(sub_ids, &1))
  end

  # Breadth first over the concepts whose choices are still to make: a
  # concept a choice selects is queued behind the ones already waiting, so
  # each choice is made against everything decided before it. Choices are
  # taken in ID order so a scope's choices are made in a stable order.
  defp decide_sub_choices(_system, character, []), do: character

  defp decide_sub_choices(system, character, [scope | queue]) do
    {character, selected} =
      system.concept_metadata
      |> Map.get(scope, %{})
      |> Map.get("choices", %{})
      |> Enum.sort_by(fn {choice_id, _choice_def} -> choice_id end)
      |> Enum.reduce({character, []}, fn choice, {character, selected} ->
        case decide_choice(system, character, scope, choice) do
          {:ok, decision, follow} ->
            {%{character | decisions: character.decisions ++ [decision]}, selected ++ follow}

          :skip ->
            {character, selected}
        end
      end)

    decide_sub_choices(system, character, queue ++ selected)
  end

  # A granted concept's choices are made once its grant holds, which is
  # only known by evaluating the character built so far. Its answers can
  # make another grant hold (a choice selecting a concept that grants), so
  # this repeats until no granted concept is left to visit. A concept
  # already visited, or with answers, isn't visited again. `visited` is a
  # map rather than a MapSet, whose opaque type dialyzer loses across the
  # recursion.
  defp decide_granted_choices(system, character, visited) do
    {_effects, resolved} = Effects.resolved_state!(system, character)
    answered = MapSet.new(character.decisions, & &1.scope)

    case system
         |> Effects.granted_concepts(character, resolved)
         |> Enum.reject(&(Map.has_key?(visited, &1) or MapSet.member?(answered, &1)))
         |> Enum.sort() do
      [] ->
        character

      granted ->
        visited = Enum.reduce(granted, visited, &Map.put(&2, &1, true))

        system
        |> decide_sub_choices(character, granted)
        |> then(&decide_granted_choices(system, &1, visited))
    end
  end

  # Returns the decision and the concepts to follow into, or :skip for a
  # choice with no valid option left: it stays pending, as it does for
  # random resolution.
  defp decide_choice(system, character, scope, {choice_id, choice_def}) do
    if TableRules.table_choice?(choice_def),
      do: random_table_decision(system.concept_metadata, scope, choice_id, choice_def),
      else: random_option_decision(system, character, scope, {choice_id, choice_def})
  end

  # random_character!/1 raises when the character it's building can't be
  # evaluated, as resolved_state!/2 does elsewhere in it.
  defp valid_options!(system, scope, choice_def, character) do
    case Advancement.valid_sub_choices(system, scope, choice_def, character) do
      {:ok, options} -> options
      {:error, {:evaluation_failed, reason}} -> raise "Evaluation failed: #{inspect(reason)}"
    end
  end

  defp random_option_decision(system, character, scope, {choice_id, choice_def}) do
    case valid_options!(system, scope, choice_def, character) do
      [] ->
        :skip

      options ->
        selected = Enum.random(options)
        decision = %Decision{scope: scope, choice: choice_id, selection: selected}

        if Map.get(choice_def, "grants_to") == "inventory",
          do: {:ok, decision, []},
          else: {:ok, decision, [{choice_def["type"], selected}]}
    end
  end

  # A table choice is rolled. A concept entry is selected and followed
  # into its own choices, like any selected concept.
  defp random_table_decision(concept_metadata, scope, choice_id, choice_def) do
    meta = Map.fetch!(concept_metadata, {Vocabulary.table_type(), choice_def["table"]})
    %{total: roll} = Dice.roll(TableRules.dice(meta))

    case TableRules.entry_for_roll(meta, roll) do
      {:text, text} ->
        {:ok, %Decision{scope: scope, choice: choice_id, selection: nil, text: text}, []}

      {:concept, type, id} ->
        {:ok, %Decision{scope: scope, choice: choice_id, selection: id}, [{type, id}]}
    end
  end

  defp sub_option_ids(meta, type_id) do
    meta
    |> Map.get("choices", %{})
    |> Enum.flat_map(fn {_, choice_def} ->
      if choice_def["type"] == type_id, do: choice_def["options"] || [], else: []
    end)
  end
end
