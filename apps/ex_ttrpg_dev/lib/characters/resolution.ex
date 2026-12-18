defmodule ExTTRPGDev.Characters.Resolution do
  @moduledoc """
  Random resolution of pending progression choices: repeatedly picking a
  resolvable entry from `Characters.Progression.pending_choices/3` and
  applying a random selection (or die roll for value progressions) until
  none remain.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.auto_resolve_pending/2`); this module hosts
  the implementation.
  """

  alias DiceLib.Basic, as: Dice
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Choices
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.Progression
  alias ExTTRPGDev.Characters.Tables
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  # Bound to an attribute for use in pattern-match positions; the name is
  # owned by ExTTRPGDev.RuleSystem.Vocabulary.
  @progression_type Vocabulary.progression_type()

  @doc """
  Randomly resolves all pending progression choices earned at level 1.

  See `ExTTRPGDev.Characters.auto_resolve_pending/2` for documentation.
  """
  def auto_resolve_pending(%LoadedSystem{} = system, %Character{} = character) do
    with {:ok, resolved, _resolutions} <-
           resolve_all(system, character, &resolvable_at_level_1?/1, &rolled_value_method/1),
         do: {:ok, resolved}
  end

  @doc """
  Randomly resolves all pending progression choices for a character, regardless of level.

  See `ExTTRPGDev.Characters.random_resolve_all/2` for documentation.
  """
  def random_resolve_all(%LoadedSystem{} = system, %Character{} = character) do
    resolve_all(system, character, &resolvable?/1, &random_value_method/1)
  end

  @doc false
  # Randomly answers every pending sub-choice (a choice of a concept the
  # character has, tables included), leaving progressions alone: what
  # random_character!/1 makes after picking roots. `{:ok, character,
  # resolutions}` or `{:error, {:evaluation_failed, reason}}`.
  def resolve_sub_choices(%LoadedSystem{} = system, %Character{} = character),
    do: resolve_all(system, character, &resolvable_sub_choice?/1, &random_value_method/1)

  defp resolvable_sub_choice?(%{scope_type: _} = entry), do: resolvable?(entry)
  defp resolvable_sub_choice?(_entry), do: false

  defp resolvable_at_level_1?(%{type: :pending, table: _, earned_at_level: level})
       when level in [nil, 1],
       do: true

  defp resolvable_at_level_1?(%{type: :pending, options: [], earned_at_level: level})
       when level in [nil, 1],
       do: false

  defp resolvable_at_level_1?(%{type: :pending, earned_at_level: level})
       when level in [nil, 1],
       do: true

  defp resolvable_at_level_1?(_), do: false

  defp resolvable?(%{type: :pending, table: _}), do: true
  defp resolvable?(%{type: :pending, options: [_ | _]}), do: true
  defp resolvable?(%{type: :pending, options: []}), do: false
  defp resolvable?(%{type: :pending, roll: roll}) when is_binary(roll), do: true
  defp resolvable?(_), do: false

  defp resolve_all(system, character, resolvable?, value_method) do
    loop = %{resolvable?: resolvable?, value_method: value_method, acc: [], skipped: %{}}
    resolve_all(system, character, loop)
  end

  # `loop` carries what's fixed for the whole resolution (`resolvable?`,
  # `value_method`) and what accumulates: `acc`, the resolutions so far,
  # newest first, and `skipped`, entries that couldn't be resolved, as map
  # keys. They stay pending, so without it the loop would pick them again
  # forever.
  defp resolve_all(%LoadedSystem{} = system, %Character{} = character, loop) do
    with {:ok, resolved} <- Effects.resolved_nodes(system, character),
         {:ok, %{choices: choices}} <- Progression.pending_choices(system, character, resolved) do
      case Enum.find(choices, &(loop.resolvable?.(&1) and not Map.has_key?(loop.skipped, &1))) do
        nil -> {:ok, character, Enum.reverse(loop.acc)}
        entry -> resolve_entry(system, character, entry, loop)
      end
    end
  end

  defp resolve_entry(system, character, entry, loop) do
    case apply_resolution(system, entry, character, loop.value_method) do
      {updated, resolution} ->
        resolve_all(system, updated, %{loop | acc: [resolution | loop.acc]})

      :skip ->
        resolve_all(system, character, %{loop | skipped: Map.put(loop.skipped, entry, true)})
    end
  end

  defp apply_resolution(system, %{type: :pending} = entry, character, value_method) do
    cond do
      Map.has_key?(entry, :table) -> resolve_table_choice(system, entry, character)
      Map.has_key?(entry, :scope_type) -> resolve_sub_choice(system, entry, character)
      Map.has_key?(entry, :options) -> resolve_selection(system, entry, character)
      true -> resolve_value(entry, character, value_method)
    end
  end

  # Answered as Characters.resolve_choice/5 answers it, so a grants_to
  # inventory choice adds its item. A choice it refuses is left pending.
  defp resolve_sub_choice(system, entry, character) do
    scope = {entry.scope_type, entry.scope_id}
    selection = Enum.random(entry.options)
    decision = %Decision{scope: scope, choice: entry.id, selection: selection}

    case Choices.resolve_choice(system, character, decision) do
      {:ok, updated, _inventory_errors} ->
        {updated, sub_choice_resolution(system, entry, selection)}

      {:error, _reason} ->
        :skip
    end
  end

  defp sub_choice_resolution(system, entry, selection) do
    concept_type =
      get_in(system.concept_metadata, [
        {entry.scope_type, entry.scope_id},
        "choices",
        entry.id,
        "type"
      ])

    %{
      name: entry.name,
      concept_type: concept_type,
      selection_id: selection,
      rolled_value: nil,
      method: nil,
      earned_at_level: Map.get(entry, :earned_at_level)
    }
  end

  defp resolve_table_choice(system, entry, character) do
    case Tables.resolve_table_choice(
           system,
           character,
           {entry.scope_type, entry.scope_id},
           entry.id,
           :roll
         ) do
      {:ok, updated, %{entry: answer}} -> {updated, table_resolution(entry, answer)}
      # Left pending for the caller, who can see why by answering it.
      {:error, _reason} -> :skip
    end
  end

  defp table_resolution(entry, answer) do
    {concept_type, selection, text} =
      case answer do
        {:text, text} -> {nil, nil, text}
        {:concept, type, id} -> {type, id, nil}
      end

    %{
      name: entry.name,
      concept_type: concept_type,
      selection_id: selection,
      text: text,
      rolled_value: nil,
      method: nil,
      earned_at_level: Map.get(entry, :earned_at_level)
    }
  end

  defp resolve_selection(system, entry, character) do
    selection = Enum.random(entry.options)
    decision = Progression.next_progression_decision(character.decisions, entry.id, selection)
    updated = %{character | decisions: character.decisions ++ [decision]}
    meta = system.concept_metadata[{@progression_type, entry.id}]

    resolution = %{
      name: entry.name,
      concept_type: meta && meta["type"],
      selection_id: selection,
      rolled_value: nil,
      method: nil,
      earned_at_level: Map.get(entry, :earned_at_level)
    }

    {updated, resolution}
  end

  defp resolve_value(entry, character, value_method) do
    {method, value} = value_method.(entry.roll)
    [node_key | _] = Expression.extract_refs(entry.effect_target)

    decision = Progression.next_progression_decision(character.decisions, entry.id, method)
    effect = %Effect{target: node_key, value: value}

    updated = %{
      character
      | decisions: character.decisions ++ [decision],
        effects: character.effects ++ [effect]
    }

    resolution = %{
      name: entry.name,
      concept_type: nil,
      selection_id: nil,
      rolled_value: value,
      method: method,
      earned_at_level: Map.get(entry, :earned_at_level)
    }

    {updated, resolution}
  end

  defp rolled_value_method(die_str) do
    {"rolled", Dice.roll("1#{die_str}") |> Enum.sum()}
  end

  defp random_value_method(die_str) do
    sides = die_str |> String.trim_leading("d") |> String.to_integer()
    average = div(sides, 2) + 1

    if :rand.uniform(2) == 1 do
      rolled_value_method(die_str)
    else
      {"average", average}
    end
  end
end
