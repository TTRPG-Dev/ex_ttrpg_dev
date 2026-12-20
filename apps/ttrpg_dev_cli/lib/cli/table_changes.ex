defmodule ExTTRPGDev.CLI.TableChanges do
  @moduledoc """
  What a table-play command changed on a character, found by comparing
  it before and after, for the CLI to report: `%{resources, applied}`.

  Comparing rather than reporting what the command named catches what
  followed from it: a resource hook applying unconscious at 0 hit points,
  a rest ending a condition or lowering exhaustion, a temporary pool
  spent before the resource.

  - `resources` — each resource whose current value, temporary pool or
    max changed: `%{id, name, current_before, current, temporary_before,
    temporary, max_before, max}`, the temporary values `nil` for a
    resource without a pool, and a max `nil` when it isn't a whole number
    (see `ExTTRPGDev.CLI.ResourcesSheet`). Hidden resources (bookkeeping) are left out.
    Sorted by name.
  - `applied` — each applied concept that was applied or removed, or
    whose level changed: `%{concept_type, concept_id, name,
    applied_before, applied, level_before, level}`. The levels are `nil`
    where the concept isn't applied, and for a concept without `levels`.
    Sorted by name.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{AppliedConcept, Character}
  alias ExTTRPGDev.CLI.ResourcesSheet
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystem.{AppliedRules, Vocabulary}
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
    |> Enum.reject(fn {id, state} ->
      hidden?(system, {type, id}) or state == Map.get(was, id)
    end)
    |> Enum.map(fn {id, state} ->
      old = Map.get(was, id, %{})

      %{
        id: id,
        name: name(system, {type, id}),
        current_before: old[:current],
        current: state.current,
        temporary_before: old[:temporary],
        temporary: state[:temporary],
        max_before: ResourcesSheet.whole_number(old[:max]),
        max: ResourcesSheet.whole_number(state.max)
      }
    end)
    |> Enum.sort_by(&{&1.name, &1.id})
  end

  defp applied(system, before, after_change) do
    was = levels(before)
    now = levels(after_change)

    was
    |> Map.keys()
    |> Enum.concat(Map.keys(now))
    |> Enum.uniq()
    |> Enum.reject(&(Map.get(was, &1) == Map.get(now, &1)))
    |> Enum.map(fn {type, id} = key ->
      leveled = AppliedRules.levels(system.concept_metadata[key] || %{}) != nil

      %{
        concept_type: type,
        concept_id: id,
        name: name(system, key),
        applied_before: Map.has_key?(was, key),
        applied: Map.has_key?(now, key),
        level_before: if(leveled, do: Map.get(was, key)),
        level: if(leveled, do: Map.get(now, key))
      }
    end)
    |> Enum.sort_by(&{&1.name, &1.concept_type, &1.concept_id})
  end

  defp levels(%Character{applied_concepts: applied}),
    do: Map.new(applied, fn %AppliedConcept{type: t, id: id, level: l} -> {{t, id}, l} end)

  defp hidden?(system, key), do: get_in(system.concept_metadata, [key, "hidden"]) == true

  defp name(system, {_type, id} = key), do: get_in(system.concept_metadata, [key, "name"]) || id
end
