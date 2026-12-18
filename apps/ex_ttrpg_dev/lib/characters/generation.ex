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
  alias ExTTRPGDev.Characters.Resolution
  alias ExTTRPGDev.RuleSystem.PcAvailability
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

  defp sub_option_ids(meta, type_id) do
    meta
    |> Map.get("choices", %{})
    |> Enum.flat_map(fn {_, choice_def} ->
      if choice_def["type"] == type_id, do: choice_def["options"] || [], else: []
    end)
  end
end
