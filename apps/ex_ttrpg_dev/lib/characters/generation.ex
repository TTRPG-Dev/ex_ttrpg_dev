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

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.GrantedItems
  alias ExTTRPGDev.Characters.Resolution
  alias ExTTRPGDev.RuleSystem.{PcAvailability, Selections}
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
    # are filtered. Sub-choices are then answered as random resolution
    # answers pending ones, one at a time against the character so far, so
    # they follow the same rules (option gates, pc_available, grants,
    # tables) as any pending choice.
    character =
      case Resolution.resolve_sub_choices(system, %{base | decisions: roots}) do
        {:ok, character, _resolutions} -> character
        {:error, {:evaluation_failed, reason}} -> raise "Evaluation failed: #{inspect(reason)}"
      end

    case Character.inventory_from_decisions(character.decisions, system) do
      {:ok, %{items: items, errors: []}} ->
        # The inventory is rebuilt from the final decisions, so a grant
        # that already holds gives its item here.
        GrantedItems.sync(system, %{character | inventory: items})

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
    for id <- Selections.root_ids(concept_metadata, type_id),
        PcAvailability.available?(concept_metadata, type_id, id),
        do: id
  end
end
