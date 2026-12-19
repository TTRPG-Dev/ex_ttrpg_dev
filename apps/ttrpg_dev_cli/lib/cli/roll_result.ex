defmodule ExTTRPGDev.CLI.RollResult do
  @moduledoc """
  The `characters.roll` response: a `ExTTRPGDev.Characters.roll!/4` result
  in JSON-safe form, with display names.

  - `concept_name`, `roll_name` — the rolled concept's and the roll's
    names (their IDs when they have none).
  - `source` — `%{type, id, name}` of the source a spell attack read its
    bonus from (the class the spell was learned through), or `nil`.
  - `dice`, `rolls`, `bonus`, `total` — as the library gives them: `rolls`
    are the kept dice as they count, after rerolls and minimums.
  - `parts` — the dice by part, `%{dice, type, rolls, total}` each: a
    damage roll's typed entries (`type` `"slashing"`), or one part with
    `type` `nil` for any other roll. Their totals add up to the dice's.
  - `mode` — `"normal"`, `"advantage"` or `"disadvantage"`.
  - `dropped` — the roll advantage or disadvantage didn't keep, as
    `%{rolls, total}`, or `nil`.
  - `rerolls` — `[%{from, to}]` for each die rerolled.
  - `critical` — `true`/`false`, or `nil` for a roll without criticals. A
    roll made with `"critical"` in the request reports the value given.
  - `modifiers` — the applied modifiers, `situational` the ones left to the
    caller: each `%{kind, value, source}` (situational ones add
    `situation`), `source` being `%{type, id, name}` of the declaring
    concept. `value` is a number, dice notation (`"1d4"`, for
    `bonus_dice` / `penalty_dice`) or `nil`.
  - `extra_dice` — what each dice modifier rolled, as
    `%{kind, dice, rolls, total, source}`, `total` negative for a penalty.
    `total` above includes them; `rolls` doesn't.
  """

  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc "Serializes `result` (from `Characters.roll!/4`) for the protocol."
  @spec serialize(map(), map()) :: map()
  def serialize(%LoadedSystem{} = system, result) do
    %{
      concept_name: name(system, {result.type_id, result.concept_id}),
      roll_name: name(system, {Vocabulary.roll_type(), result.roll_id}),
      source: source(system, result.source),
      dice: result.dice,
      rolls: result.rolls,
      parts: Enum.map(result.parts, &Map.take(&1, [:dice, :type, :rolls, :total])),
      bonus: result.bonus,
      total: result.total,
      mode: Atom.to_string(result.mode),
      dropped: result.dropped && Map.take(result.dropped, [:rolls, :total]),
      rerolls: result.rerolls,
      critical: result.critical,
      modifiers: Enum.map(result.modifiers, &modifier(system, &1)),
      situational: Enum.map(result.situational, &modifier(system, &1)),
      extra_dice:
        Enum.map(result.extra_dice, &with_source(system, &1, [:kind, :dice, :rolls, :total]))
    }
  end

  defp source(_system, nil), do: nil
  defp source(system, {type, id} = key), do: %{type: type, id: id, name: name(system, key)}

  defp modifier(system, modifier), do: with_source(system, modifier, [:kind, :value, :situation])

  defp with_source(system, %{source: {type, id} = source} = map, keys) do
    map
    |> Map.take(keys)
    |> Map.put(:source, %{type: type, id: id, name: name(system, source)})
  end

  defp name(system, {_type, id} = key) do
    case system.concept_metadata[key] do
      %{"name" => name} when is_binary(name) -> name
      _ -> id
    end
  end
end
