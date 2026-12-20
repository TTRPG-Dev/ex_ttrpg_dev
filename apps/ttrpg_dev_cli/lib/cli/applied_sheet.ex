defmodule ExTTRPGDev.CLI.AppliedSheet do
  @moduledoc """
  A character's applied concepts (conditions, states) in JSON-safe form,
  for the sheet's `applied` section and table-play change reports.

  `applied/2` gives one entry per applied concept, in the order applied
  (see `ExTTRPGDev.Characters.applied/2`), leaving out those with
  `hidden = true`, as the sheet leaves out every hidden concept. An entry
  the system no longer declares (or of a type it no longer lists as
  appliable) is inactive, but still listed with `inactive: true`, no
  level and no durations, so the player can see it and remove it:

  - `concept_type`, `concept_id`, `name`, and `type_name` (the concept
    type's name, "Condition");
  - `level` — the applied level for a concept with `levels`, else `nil`;
  - `inactive` — `true` for an entry the system no longer declares;
  - `durations` — one per application still running, each
    `%{ends_on, time_left}`: `ends_on` the events it counts down,
    `[%{event, name, remaining}]`, and `time_left` the time it has left,
    `%{amount, unit, unit_name}`, or `nil` when it isn't limited in time.
    A duration with neither never ends.

  Time left is counted in the system's base unit (seconds in the SRD), so
  it's shown in the largest unit it's a whole number of: 600 seconds is
  10 minutes, 66 seconds is 11 rounds. A unit the system no longer
  declares is shown as saved.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{AppliedConcept, Character, Duration}
  alias ExTTRPGDev.Characters.Duration.{Countdown, TimeLeft}
  alias ExTTRPGDev.RuleSystem.{AppliedRules, TimeRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc "The character's applied concepts, as described above."
  @spec applied(LoadedSystem.t(), Character.t()) :: [map()]
  def applied(%LoadedSystem{} = system, %Character{} = character) do
    units = TimeRules.units(system.concept_metadata)
    active = Map.new(Characters.applied(system, character), &{AppliedConcept.key(&1), &1})

    character.applied_concepts
    |> Enum.uniq_by(&AppliedConcept.key/1)
    |> Enum.reject(&hidden?(system, &1))
    |> Enum.map(fn applied ->
      case Map.fetch(active, AppliedConcept.key(applied)) do
        {:ok, filled} -> entry(system, units, filled)
        :error -> inactive_entry(system, applied)
      end
    end)
  end

  # An entry the system no longer declares, or of a type it no longer
  # lists as appliable: inactive, but listed so the player can see it
  # and remove it.
  defp inactive_entry(system, %AppliedConcept{type: type, id: id}) do
    %{
      concept_type: type,
      concept_id: id,
      name: name(system, {type, id}),
      type_name: type_name(system, type),
      level: nil,
      durations: [],
      inactive: true
    }
  end

  defp hidden?(system, %AppliedConcept{type: type, id: id}),
    do: get_in(system.concept_metadata, [{type, id}, "hidden"]) == true

  defp entry(system, units, %AppliedConcept{type: type, id: id} = applied) do
    meta = system.concept_metadata[{type, id}]

    %{
      concept_type: type,
      concept_id: id,
      name: meta["name"] || id,
      type_name: type_name(system, type),
      level: if(AppliedRules.levels(meta), do: applied.level),
      durations: Enum.map(applied.durations, &duration(system, units, &1)),
      inactive: false
    }
  end

  defp duration(system, units, %Duration{ends_on: ends_on, time_left: time_left}) do
    %{
      ends_on: Enum.map(ends_on, &countdown(system, &1)),
      time_left: time_left(system, units, time_left)
    }
  end

  defp countdown(system, %Countdown{event: event, remaining: remaining}),
    do: %{
      event: event,
      name: name(system, {Vocabulary.event_type(), event}),
      remaining: remaining
    }

  defp time_left(_system, _units, nil), do: nil

  defp time_left(system, units, %TimeLeft{remaining: remaining, unit: unit}) do
    {amount, unit} =
      case Map.fetch(units, unit) do
        {:ok, factor} -> largest_whole_unit(units, remaining * factor, unit)
        :error -> {remaining, unit}
      end

    %{amount: amount, unit: unit, unit_name: name(system, {Vocabulary.time_unit_type(), unit})}
  end

  @doc """
  `base` base units as `{amount, unit}` in the largest of `units` (from
  `ExTTRPGDev.RuleSystem.TimeRules.units/1`) it's a whole number of.
  Between units of the same length, `prefer` (the unit the time was saved
  in) wins, then the larger id, so the choice never depends on map order.

      iex> units = %{"second" => 1, "round" => 6, "minute" => 60}
      iex> ExTTRPGDev.CLI.AppliedSheet.largest_whole_unit(units, 600)
      {10, "minute"}
      iex> ExTTRPGDev.CLI.AppliedSheet.largest_whole_unit(units, 66)
      {11, "round"}
      iex> ExTTRPGDev.CLI.AppliedSheet.largest_whole_unit(units, 7)
      {7, "second"}
      iex> tied = %{"second" => 1, "round" => 6, "turn" => 6}
      iex> ExTTRPGDev.CLI.AppliedSheet.largest_whole_unit(tied, 60, "round")
      {10, "round"}
      iex> ExTTRPGDev.CLI.AppliedSheet.largest_whole_unit(tied, 60, "second")
      {10, "turn"}
  """
  @spec largest_whole_unit(%{String.t() => pos_integer()}, pos_integer(), String.t() | nil) ::
          {pos_integer(), String.t()}
  def largest_whole_unit(units, base, prefer \\ nil) do
    {unit, factor} =
      units
      |> Enum.filter(fn {_unit, factor} -> rem(base, factor) == 0 end)
      |> Enum.max_by(fn {unit, factor} -> {factor, unit == prefer, unit} end)

    {div(base, factor), unit}
  end

  defp type_name(system, type) do
    Enum.find_value(system.module.concept_types, type, &(&1.id == type && &1.name))
  end

  defp name(system, {_type, id} = key), do: get_in(system.concept_metadata, [key, "name"]) || id
end
