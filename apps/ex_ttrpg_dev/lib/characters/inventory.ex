defmodule ExTTRPGDev.Characters.Inventory do
  @moduledoc """
  Adding items to a character's inventory and setting their fields, held
  to the activation caps (`max_active`) of the system's inventory rules
  (see "Activation caps" in `ExTTRPGDev.RuleSystem.InventoryRules`) and
  to their concepts' activation requirements (see
  `ExTTRPGDev.RuleSystem.ActivationRules`).

  An item's contributions can move a resource's max (an item's field
  turning its effects on or off through `requires_field`, or the item
  arriving), so each change records the clamp of kept resources and runs
  `on_depleted` for one it takes to 0, as applying a concept does.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (`add_item/5`, `set_item_field/5`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.ActivationRequirements
  alias ExTTRPGDev.Characters.Change
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  Adds an item of concept `{type_id, concept_id}` to the character's
  inventory.

  See `ExTTRPGDev.Characters.add_item/5` for documentation.
  """
  def add_item(%LoadedSystem{} = system, %Character{} = character, {type_id, concept_id}, fields) do
    with {:ok, item} <- InventoryItem.new(type_id, concept_id, system.inventory_rules, fields),
         true_fields = true_fields(system, item),
         capped = capped(system, item, true_fields),
         :ok <- check_caps(system, character, character.inventory, capped),
         :ok <- check_requirements(system, character, item, true_fields) do
      {:ok,
       %Change{
         before: character,
         after: %{character | inventory: character.inventory ++ [item]}
       }}
    end
  end

  @doc """
  Sets field `field` of the character's inventory item at `index`.

  See `ExTTRPGDev.Characters.set_item_field/5` for documentation.
  """
  def set_item_field(%LoadedSystem{} = system, %Character{} = character, index, {field, value}) do
    with {:ok, item} <- fetch_item(character, index),
         {:ok, updated} <- InventoryItem.set_field(item, field, value, system.inventory_rules),
         newly_true = newly_true(system, item, field),
         capped = capped(system, updated, newly_true),
         others = List.delete_at(character.inventory, index),
         :ok <- check_caps(system, character, others, capped),
         :ok <- check_requirements(system, character, updated, newly_true) do
      {:ok,
       %Change{
         before: character,
         after: %{character | inventory: List.replace_at(character.inventory, index, updated)}
       }}
    end
  end

  defp fetch_item(%Character{inventory: inventory}, index)
       when is_integer(index) and index >= 0 and index < length(inventory),
       do: {:ok, Enum.at(inventory, index)}

  defp fetch_item(_character, index), do: {:error, {:no_inventory_item, index}}

  # Setting a field that is already true adds nothing to its count, so is
  # never refused, even over a cap that has since dropped.
  defp newly_true(system, %InventoryItem{} = before, field) do
    if true?(system, before, field), do: [], else: [field]
  end

  defp true_fields(system, %InventoryItem{} = item),
    do:
      for(
        {field, true} <- Enum.sort(InventoryItem.fields(item, system.inventory_rules)),
        do: field
      )

  # Read through the schema defaults, so an item saved before its type
  # gained a field counts as having the default.
  defp true?(system, %InventoryItem{} = item, field),
    do: InventoryItem.fields(item, system.inventory_rules)[field] == true

  # The capped fields of `fields` that `item` has true, as
  # `{type_id, field, formula}`.
  defp capped(system, %InventoryItem{concept_type: type_id} = item, fields) do
    for field <- fields,
        true?(system, item, field),
        formula = InventoryRules.max_active(system.inventory_rules, type_id, field),
        formula != nil,
        do: {type_id, field, formula}
  end

  # `others` are the character's items other than the one being added or
  # changed, which are counted. Caps are evaluated against the character
  # as it is, once, and only when there are any.
  defp check_caps(_system, _character, _others, []), do: :ok

  defp check_caps(system, character, others, capped) do
    with {:ok, resolved} <- Effects.resolved_nodes(system, character),
         do: Enum.find_value(capped, :ok, &cap_problem(system, &1, others, resolved))
  end

  defp cap_problem(system, {type_id, field, formula}, others, resolved) do
    case Expression.evaluate(formula, resolved) do
      {:ok, cap} when is_integer(cap) and cap >= 0 ->
        if active_count(system, others, {type_id, field}) < cap,
          do: nil,
          else: {:error, {:cap_reached, field, cap}}

      {:ok, other} ->
        {:error, {:invalid_cap, field, other}}

      {:error, reason} ->
        {:error, {:invalid_cap, field, reason}}
    end
  end

  # The activation requirements of `fields` that `item` has true, checked
  # after the caps: an attempt a cap rules out is never made, so it can't
  # fail a requirement.
  defp check_requirements(system, character, %InventoryItem{} = item, fields) do
    activations =
      for field <- fields,
          true?(system, item, field),
          do: {{item.concept_type, item.concept_id}, field}

    ActivationRequirements.check(system, character, activations)
  end

  defp active_count(system, items, {type_id, field}),
    do: Enum.count(items, &(&1.concept_type == type_id and true?(system, &1, field)))
end
