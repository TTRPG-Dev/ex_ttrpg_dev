defmodule ExTTRPGDev.Characters.GrantedItems do
  @moduledoc """
  Keeps the items a character carries through grants in step with which
  grants hold (see "Granting an item" in `ExTTRPGDev.RuleSystem.GrantRules`).

  A grant of a concept of an inventory type holds while the concept
  granting it is active and the grant's `when` holds. While it does, the
  character has one item of it whose `source` is the granting concept;
  `sync/2` adds the item when the grant starts holding and removes it when
  the grant lapses, so an item granted again comes back with its type's
  default fields.

  Which items are a grant's is read, not saved: an item is a grant's when
  its source grants its concept. Every `ExTTRPGDev.Characters` function
  that changes a character ends with `sync/2` (through
  `Characters.Change`'s shared step), and so does creating one.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.GrantRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The character with an item for each grant of an item that holds, and
  none for a grant that doesn't. A system in which no concept grants an
  item returns the character as is without evaluating it, and so does a
  character that doesn't evaluate: which grants hold is unknown, so
  nothing is added or removed.
  """
  @spec sync(LoadedSystem.t(), Character.t()) :: Character.t()
  def sync(%LoadedSystem{} = system, %Character{} = character) do
    item_types = item_types(system)

    with true <- grants_items?(system.concept_metadata, item_types),
         {:ok, {_effects, resolved}} <- Effects.resolved_state(system, character) do
      active = Effects.active_concepts(system, character, resolved)
      held = held_grants(system.concept_metadata, item_types, {active, resolved})
      %{character | inventory: in_step(system, character.inventory, held)}
    else
      _ -> character
    end
  end

  defp item_types(%LoadedSystem{inventory_rules: %{types: types}}), do: Map.keys(types)
  defp item_types(_system), do: []

  defp grants_items?(concept_metadata, item_types) do
    Enum.any?(concept_metadata, fn {_key, meta} ->
      Enum.any?(GrantRules.grants(meta), &(&1.type in item_types))
    end)
  end

  # The grants of items that hold, as `{type, id, source}`: each active
  # concept's grants of an inventory type whose `when` holds.
  defp held_grants(concept_metadata, item_types, {active, resolved}) do
    for source <- active,
        %{type: type, id: id, when: condition} <-
          GrantRules.grants(Map.get(concept_metadata, source, %{})),
        type in item_types,
        Map.has_key?(concept_metadata, {type, id}),
        holds?(condition, resolved),
        into: MapSet.new(),
        do: {type, id, source}
  end

  # Truthiness as an effect's `when` has it. A `when` that doesn't
  # evaluate doesn't hold.
  defp holds?(nil, _resolved), do: true

  defp holds?(condition, resolved) do
    case Expression.evaluate(condition, resolved) do
      {:ok, held} when is_boolean(held) -> held
      {:ok, n} when is_number(n) -> n != 0
      _ -> false
    end
  end

  # The inventory without a grant's items whose grant doesn't hold, and
  # with an item for each held grant it lacks, appended in grant order.
  defp in_step(system, inventory, held) do
    kept = Enum.reject(inventory, &(granted?(system, &1) and grant_of(&1) not in held))
    present = for item <- kept, granted?(system, item), into: MapSet.new(), do: grant_of(item)

    added =
      for {type, id, source} = grant <- Enum.sort(held),
          grant not in present,
          {:ok, item} <- [InventoryItem.new(type, id, system.inventory_rules)],
          do: %{item | source: source}

    kept ++ added
  end

  defp grant_of(%InventoryItem{concept_type: type, concept_id: id, source: source}),
    do: {type, id, source}

  # An item is a grant's when its source grants its concept.
  defp granted?(system, %InventoryItem{source: {_, _} = source} = item) do
    system.concept_metadata
    |> Map.get(source, %{})
    |> GrantRules.grants()
    |> Enum.any?(&(&1.type == item.concept_type and &1.id == item.concept_id))
  end

  defp granted?(_system, _item), do: false
end
