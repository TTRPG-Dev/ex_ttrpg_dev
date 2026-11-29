defmodule ExTTRPGDev.Characters.Resources do
  @moduledoc """
  Table-time character state: the resources a character spends and
  recovers (hit points, Hit Dice, spell slots, limited-use features).

  A character stores only how much of each resource it has used (and any
  temporary pool, see `ExTTRPGDev.Characters.Character`). That usage
  contributes to each resource's `used` node, and the resource's `current`
  node is derived from it and the resource's `max` (see "Resources, events
  and resource actions" in `ExTTRPGDev.RuleSystem.Loader`).

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.resources/2`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.RuleSystem.{Effect, ResourceRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @resource_type Vocabulary.resource_type()

  @doc """
  The effects through which a character's stored usage reaches its
  resources' `used` and `temporary` nodes.

  Usage of a resource the system doesn't declare (e.g. one removed from
  the system since) is left out.
  """
  @spec usage_effects(map(), Character.t()) :: [Effect.t()]
  def usage_effects(system, %Character{resource_usage: usage}) do
    fields = Vocabulary.resource_fields()

    usage
    |> Enum.sort()
    |> Enum.flat_map(fn {id, %{used: used, temporary: temporary}} ->
      [{fields.used, used}, {fields.temporary, temporary}]
      |> Enum.filter(fn {field, value} ->
        value != 0 and Map.has_key?(system.nodes, {@resource_type, id, field})
      end)
      |> Enum.map(fn {field, value} ->
        %Effect{source: nil, target: {@resource_type, id, field}, value: value}
      end)
    end)
  end

  @doc """
  Returns every resource the system declares, with its current and max
  value for the character.

  See `ExTTRPGDev.Characters.resources/2` for documentation.
  """
  def resources(%LoadedSystem{} = system, %Character{} = character) do
    {_effects, resolved} = Effects.resolved_state(system, character)
    fields = Vocabulary.resource_fields()

    for {{@resource_type, id}, meta} <- system.concept_metadata, into: %{} do
      value = &resolved[{@resource_type, id, &1}]
      state = %{current: value.(fields.current), max: value.(fields.max)}

      state =
        if ResourceRules.temporary?(meta),
          do: Map.put(state, :temporary, value.(fields.temporary)),
          else: state

      {id, state}
    end
  end
end
