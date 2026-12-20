defmodule ExTTRPGDev.Characters.Instantiation do
  @moduledoc """
  Instantiating a character from a concept with fixed values (a creature,
  an NPC), instead of rolling one.

  Callers should use the delegating function on `ExTTRPGDev.Characters`
  (`ExTTRPGDev.Characters.instantiate/3`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.{Character, Decision, GrantedItems, Metadata}
  alias ExTTRPGDev.RuleSystem.InstanceRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  Builds a character from an instantiable concept.

  See `ExTTRPGDev.Characters.instantiate/3` for documentation.
  """
  def instantiate(%LoadedSystem{} = system, type_id, concept_id) do
    key = {type_id, concept_id}

    with {:ok, meta} <- fetch_instantiable(system, key),
         decisions = decisions(meta, key),
         {:ok, inventory} <- starting_inventory(system, decisions) do
      name = Map.get(meta, "name", concept_id)

      character = %Character{
        name: name,
        generated_values: InstanceRules.fixed_values(meta),
        decisions: decisions,
        inventory: inventory,
        metadata: %Metadata{
          slug: Character.slugify(name),
          rule_system: system.module.slug,
          rule_system_version: system.module.version
        }
      }

      {:ok, GrantedItems.sync(system, character)}
    end
  end

  defp fetch_instantiable(system, key) do
    case Map.fetch(system.concept_metadata, key) do
      :error ->
        {:error, {:unknown_concept, key}}

      {:ok, meta} ->
        if InstanceRules.instantiable?(meta),
          do: {:ok, meta},
          else: {:error, {:not_instantiable, key}}
    end
  end

  # The concept itself is the first root decision, so its own
  # `contributes` apply and its `starting_equipment` is granted. Its
  # `decisions` keep their `apply`, so a race its stat block already
  # includes is attributed, not applied.
  defp decisions(meta, {type_id, concept_id}) do
    declared =
      for {choice, selection, apply} <- InstanceRules.decisions(meta),
          do: %Decision{scope: nil, choice: choice, selection: selection, apply: apply}

    [%Decision{scope: nil, choice: type_id, selection: concept_id} | declared]
  end

  defp starting_inventory(system, decisions) do
    case Character.inventory_from_decisions(decisions, system) do
      {:ok, %{items: items, errors: []}} -> {:ok, items}
      {:ok, %{errors: errors}} -> {:error, {:invalid_starting_equipment, errors}}
    end
  end
end
