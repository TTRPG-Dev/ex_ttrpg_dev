defmodule ExTTRPGDev.CLI.ResourcesSheet do
  @moduledoc """
  A character's resources and resource actions in JSON-safe form, for the
  sheet's `resources` section and the `characters.resources` response.

  - `resources/3` — one entry per resource the character has:
    `%{id, name, current, max, temporary, unlimited}`, `temporary` being
    `nil` for a resource without a temporary pool, and `unlimited`
    whether the resource's `unlimited_when` holds now (`false` for one
    without it). Sorted by name. `max` is `nil` when
    the system's max isn't a whole number (an unrounded `/` gives a
    fraction, and the library reads such a resource's current as 0; see
    "Whole-number amounts" in `ExTTRPGDev.RuleSystem.ResourceRules`):
    one badly written resource mustn't break the sheet, and it's still
    listed, so the player sees something's wrong.
  - `actions/2` — one entry per resource action:
    `%{id, name, available, during, error}`, `during` being `nil` for an
    action that isn't limited to events, else `[%{id, name}]` of the
    events, and `error` the message for an action whose `available_when`
    doesn't evaluate (it's then unavailable), else `nil`.
    `available` is `ExTTRPGDev.Characters.resource_actions/2`'s. Sorted by
    name.

  A resource the character has none of (a max of 0, no temporary pool
  left and not unlimited, such as a fighter's d6 Hit Dice) is left out: every class's
  resources would otherwise be rows on every character. So is one with
  `hidden = true`, which is bookkeeping (the SRD's Hit Dice regain
  budget). Both can still be spent and restored by ID. For the same
  reason an action that spends or restores a resource the character has
  none of (a fighter's "Spend a Hit Die (d6)") is left out of `actions/2`:
  it could never be performed, or would restore nothing. An action
  restoring into a temporary pool (`temporary = true` in its `restores`)
  is the exception on the restored side: the pool isn't capped by the
  max, so it adds to a resource the character has none of (a sorcerer
  creating a 4th-level slot before having any), and only what it spends
  must be held.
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
        max: whole_number(value.(fields.max)),
        temporary: temporary,
        unlimited: ResourceRules.unlimited?(resolved, id)
      }
    end)
    |> Enum.filter(&held?(%{&1 | temporary: &1.temporary || 0}))
    |> Enum.sort_by(&{&1.name, &1.id})
  end

  @doc """
  The system's resource actions and whether the character can perform
  each now, raising toward the rescue boundary on a library error.
  """
  @spec actions(LoadedSystem.t(), Character.t()) :: [map()]
  def actions(%LoadedSystem{} = system, %Character{} = character) do
    action_type = Vocabulary.resource_action_type()
    resources = Errors.unwrap!(Characters.resources(system, character))

    system
    |> Characters.resource_actions(character)
    |> Errors.unwrap!()
    |> Enum.filter(fn {id, _state} -> for_held_resources?(system, id, resources) end)
    |> Enum.map(fn {id, %{available: available, during: during, error: error}} ->
      %{
        id: id,
        name: name(system, {action_type, id}),
        available: available,
        during: events(system, during),
        error: error && Errors.message(error)
      }
    end)
    |> Enum.sort_by(&{&1.name, &1.id})
  end

  # Whether every resource an exchange spends or restores is one the
  # character has some of. A restore into a temporary pool isn't capped
  # by the max, so only what's spent must be held. A rolled outcome
  # action's outcomes are left alone: only the one matched changes
  # anything.
  defp for_held_resources?(system, id, resources) do
    case ResourceRules.action(system.concept_metadata[{Vocabulary.resource_action_type(), id}]) do
      %{kind: :exchange, spends: {spent, _}, restores_temporary: true} ->
        held?(resources[spent])

      %{kind: :exchange, spends: {spent, _}, restores: restores} ->
        Enum.all?([spent | restored_ids(restores)], &held?(resources[&1]))

      _rolled ->
        true
    end
  end

  @doc """
  `value` when it's a whole number, 0 or more, else `nil`: a resource's
  max as the protocol carries it (a fraction or dice can't be shown as
  one, and dice can't be JSON-encoded).
  """
  @spec whole_number(term()) :: non_neg_integer() | nil
  def whole_number(value) when is_integer(value) and value >= 0, do: value
  def whole_number(_value), do: nil

  defp restored_ids(nil), do: []
  defp restored_ids({id, _amount}), do: [id]

  # A max that isn't a whole number (nil here) counts as held, so the
  # broken resource stays in view. An unlimited one is held whatever its
  # max (Relentless Rage's is 0).
  defp held?(%{max: max} = state),
    do: max != 0 or Map.get(state, :temporary, 0) != 0 or Map.get(state, :unlimited, false)

  defp held?(nil), do: false

  defp events(_system, nil), do: nil

  defp events(system, ids) do
    event_type = Vocabulary.event_type()
    Enum.map(ids, &%{id: &1, name: name(system, {event_type, &1})})
  end

  defp name(system, key), do: get_in(system.concept_metadata, [key, "name"]) || elem(key, 1)
end
