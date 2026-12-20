defmodule ExTTRPGDev.CLI.SpellsSheet do
  @moduledoc """
  The `characters.spells` response for one preparation type:

  - `classes` — one entry per class the character prepares through (a
    multiclassed caster has one per spellcasting class): `class`, `name`,
    `preparation_mode`, `cap` (when it has one), `eligible_items`,
    `prepared_items`, `always_active`, and its `spell_save_dc` and
    `spell_attack_bonus`;
  - `other_sources` — one entry per other concept the character holds
    items from (a high elf's cantrip is the high elf's): `type`, `id`,
    `name`, `items` (concept ids, in inventory order), and its
    `spell_save_dc` and `spell_attack_bonus`.

  `spell_save_dc` and `spell_attack_bonus` are the source concept's nodes
  of those names, as the SRD gives each caster class and each race with
  spells, or `nil` when it has none. Those names are the SRD's: the
  engine is allowed to know its systems.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, InventoryItem}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @spellcasting_fields ~w(spell_save_dc spell_attack_bonus)

  @doc """
  Builds the response for `type_id`, a preparation type. Returns
  `{:ok, map}`, or `{:error, reason}` from the library.
  """
  @spec build(LoadedSystem.t(), Character.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def build(%LoadedSystem{} = system, %Character{} = character, type_id) do
    with {:ok, states} <- Characters.preparation_state(system, character, type_id),
         {:ok, {_effects, resolved}} <- Characters.resolved_state(system, character) do
      classes = Enum.map(states, & &1.concept)

      {:ok,
       %{
         classes: Enum.map(states, &class_entry(system, resolved, &1)),
         other_sources: other_sources(system, resolved, {character, type_id}, classes)
       }}
    end
  end

  defp class_entry(system, resolved, %{concept: {_type, id} = concept} = state) do
    %{
      class: id,
      name: name(system, concept),
      preparation_mode: state.mode,
      eligible_items: state.eligible,
      prepared_items: state.prepared,
      always_active: state.always_prepared
    }
    |> maybe_put(:cap, state.cap)
    |> Map.merge(spellcasting(resolved, concept))
  end

  # The type's items whose source is a concept other than a preparing
  # class, grouped by source in the order they're first held.
  defp other_sources(system, resolved, {character, type_id}, classes) do
    character.inventory
    |> Enum.filter(fn
      %InventoryItem{concept_type: ^type_id, source: {_, _} = source} -> source not in classes
      _ -> false
    end)
    |> Enum.group_by(& &1.source, & &1.concept_id)
    |> Enum.sort_by(fn {source, _items} -> first_index(character.inventory, source) end)
    |> Enum.map(fn {{type, id} = source, items} ->
      %{type: type, id: id, name: name(system, source), items: items}
      |> Map.merge(spellcasting(resolved, source))
    end)
  end

  defp first_index(inventory, source), do: Enum.find_index(inventory, &(&1.source == source))

  defp spellcasting(resolved, {type, id}),
    do: Map.new(@spellcasting_fields, &{String.to_atom(&1), resolved[{type, id, &1}]})

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp name(system, {_type, id} = key),
    do: get_in(system.concept_metadata, [key, "name"]) || id
end
