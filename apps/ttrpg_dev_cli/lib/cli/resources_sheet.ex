defmodule ExTTRPGDev.CLI.ResourcesSheet do
  @moduledoc """
  A character's resources and resource actions in JSON-safe form, for the
  sheet's `resources` section and the `characters.resources` response.

  - `resources/3` — one entry per resource the character has:
    `%{id, name, current, max, temporary}`, `temporary` being `nil` for a
    resource without a temporary pool. Sorted by name.
  - `actions/2` — one entry per resource action:
    `%{id, name, available, during}`, `during` being `nil` for an action
    that isn't limited to events, else `[%{id, name}]` of the events.
    `available` is `ExTTRPGDev.Characters.resource_actions/2`'s. Sorted by
    name.

  A resource the character has none of (a max of 0 and no temporary pool
  left, such as a fighter's d6 Hit Dice) is left out: every class's
  resources would otherwise be rows on every character. So is one with
  `hidden = true`, which is bookkeeping (the SRD's Hit Dice regain
  budget). Both can still be spent and restored by ID.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystem.{ResourceRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The character's resources, from `resolved` when given (the character's
  resolved nodes, saving an evaluation), raising toward the rescue
  boundary when it can't be evaluated.
  """
  @spec resources(LoadedSystem.t(), Character.t(), map() | nil) :: [map()]
  def resources(%LoadedSystem{} = system, %Character{} = character, resolved \\ nil) do
    resolved = resolved || elem(Errors.unwrap!(Characters.resolved_state(system, character)), 1)
    fields = Vocabulary.resource_fields()
    type = Vocabulary.resource_type()

    system.concept_metadata
    |> Enum.filter(fn {{t, _id}, meta} -> t == type and not Map.get(meta, "hidden", false) end)
    |> Enum.map(fn {{_t, id}, meta} ->
      value = &resolved[{type, id, &1}]
      temporary = if ResourceRules.temporary?(meta), do: value.(fields.temporary) || 0

      %{
        id: id,
        name: meta["name"] || id,
        current: value.(fields.current),
        max: value.(fields.max),
        temporary: temporary
      }
    end)
    |> Enum.reject(&(&1.max == 0 and (&1.temporary || 0) == 0))
    |> Enum.sort_by(&{&1.name, &1.id})
  end

  @doc """
  The system's resource actions and whether the character can perform
  each now, raising toward the rescue boundary on a library error.
  """
  @spec actions(LoadedSystem.t(), Character.t()) :: [map()]
  def actions(%LoadedSystem{} = system, %Character{} = character) do
    action_type = Vocabulary.resource_action_type()

    system
    |> Characters.resource_actions(character)
    |> Errors.unwrap!()
    |> Enum.map(fn {id, %{available: available, during: during}} ->
      %{
        id: id,
        name: name(system, {action_type, id}),
        available: available,
        during: events(system, during)
      }
    end)
    |> Enum.sort_by(&{&1.name, &1.id})
  end

  defp events(_system, nil), do: nil

  defp events(system, ids) do
    event_type = Vocabulary.event_type()
    Enum.map(ids, &%{id: &1, name: name(system, {event_type, &1})})
  end

  defp name(system, key), do: get_in(system.concept_metadata, [key, "name"]) || elem(key, 1)
end
