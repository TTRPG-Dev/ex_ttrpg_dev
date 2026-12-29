defmodule ExTTRPGDev.CLI.TableChanges do
  @moduledoc """
  What a table-play command changed on a character, found by comparing
  it before and after, for the CLI to report: `%{resources, applied}`.

  Comparing rather than reporting what the command named catches what
  followed from it: a resource hook applying unconscious at 0 hit points,
  a rest ending a condition or lowering exhaustion, a temporary pool
  spent before the resource.

  - `resources` — each resource whose current value, temporary pool,
    max or unlimited state changed, or whose uses changed while it was
    unlimited: `%{id, name, current_before, current, temporary_before,
    temporary, max_before, max, unlimited_before, unlimited, used_before,
    used}`, the temporary values `nil` for a resource without a pool, and
    a max `nil` when it isn't a whole number (see
    `ExTTRPGDev.CLI.ResourcesSheet`). `used_before` and `used` are the
    uses counted, only for a resource unlimited before or after (else
    `nil`): spending one past 0 changes nothing else, so they're what
    shows a spend of Relentless Rage or a 20th-level barbarian's seventh
    rage. Hidden resources (bookkeeping) are left out. Sorted by name.
  - `applied` — each applied concept that was applied or removed, or
    whose level or durations changed (applied again, time passed, an
    event counted down): `%{concept_type, concept_id, name,
    applied_before, applied, level_before, level, durations}`. The levels
    are `nil` where the concept isn't applied, and for a concept without
    `levels`. `durations` are what it has left after the change, as
    `ExTTRPGDev.CLI.AppliedSheet` gives them (`[]` once removed). Sorted
    by name.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.CLI.{AppliedSheet, ResourcesSheet}
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The changes from `before` to `after`, raising toward the rescue
  boundary when either can't be evaluated.
  """
  @spec between(LoadedSystem.t(), Character.t(), Character.t()) :: map()
  def between(%LoadedSystem{} = system, %Character{} = before, %Character{} = after_change) do
    %{
      resources: resources(system, before, after_change),
      applied: applied(system, before, after_change)
    }
  end

  defp resources(system, before, after_change) do
    was = Errors.unwrap!(Characters.resources(system, before))
    now = Errors.unwrap!(Characters.resources(system, after_change))
    type = Vocabulary.resource_type()

    now
    |> Enum.map(fn {id, state} ->
      old = Map.get(was, id, %{})
      unlimited? = old[:unlimited] == true or state[:unlimited] == true
      uses = &if(unlimited?, do: uses(&1, id))

      %{
        id: id,
        name: name(system, {type, id}),
        current_before: old[:current],
        current: state.current,
        temporary_before: old[:temporary],
        temporary: state[:temporary],
        max_before: ResourcesSheet.whole_number(old[:max]),
        max: ResourcesSheet.whole_number(state.max),
        unlimited_before: old[:unlimited] == true,
        unlimited: state[:unlimited] == true,
        used_before: uses.(before),
        used: uses.(after_change)
      }
      |> then(&{&1, state == Map.get(was, id) and &1.used_before == &1.used})
    end)
    |> Enum.reject(fn {%{id: id}, unchanged?} -> unchanged? or hidden?(system, {type, id}) end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort_by(&{&1.name, &1.id})
  end

  # The uses a character has recorded of a resource. An unlimited resource
  # can't keep its current value (the load refuses `keeps = "current"`
  # with `unlimited_when`), so what's stored is what its `used` node reads.
  defp uses(%Character{resource_usage: usage}, id), do: get_in(usage, [id, :used]) || 0

  defp applied(system, before, after_change) do
    was = applied_by_key(system, before)
    now = applied_by_key(system, after_change)

    was
    |> Map.keys()
    |> Enum.concat(Map.keys(now))
    |> Enum.uniq()
    |> Enum.reject(&(Map.get(was, &1) == Map.get(now, &1)))
    |> Enum.map(fn {type, id} = key ->
      old = Map.get(was, key)
      new = Map.get(now, key)

      %{
        concept_type: type,
        concept_id: id,
        name: name(system, key),
        applied_before: old != nil,
        applied: new != nil,
        level_before: old && old.level,
        level: new && new.level,
        durations: if(new, do: new.durations, else: [])
      }
    end)
    |> Enum.sort_by(&{&1.name, &1.concept_type, &1.concept_id})
  end

  defp applied_by_key(system, character) do
    system
    |> AppliedSheet.applied(character)
    |> Map.new(&{{&1.concept_type, &1.concept_id}, &1})
  end

  defp hidden?(system, key), do: get_in(system.concept_metadata, [key, "hidden"]) == true

  defp name(system, {_type, id} = key), do: get_in(system.concept_metadata, [key, "name"]) || id
end
