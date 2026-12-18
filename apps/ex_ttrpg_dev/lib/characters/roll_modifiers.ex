defmodule ExTTRPGDev.Characters.RollModifiers do
  @moduledoc """
  The roll modifiers in effect for a character's roll, and rolling a roll's
  dice with them (see "Roll modifiers" in `ExTTRPGDev.RuleSystem.RollRules`).

  Used by `ExTTRPGDev.Characters.Rolls`.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.RuleSystem.{Dice, Evaluator, Expression, RollRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @typedoc """
  A modifier in effect for a roll, as a roll result reports it: `situation`
  is `nil` on an applied one.
  """
  @type reported :: %{
          kind: String.t(),
          value: pos_integer() | String.t() | nil,
          source: {String.t(), String.t()},
          situation: String.t() | nil
        }

  @doc """
  The modifiers in effect for the character's roll `{roll_id, concept_id}`
  (roll `roll_id` for concept `concept_id`), given the character's resolved
  nodes, as `{applied, situational}`: those whose `when` and
  `target_when` hold, without and with a `situation`.

  They come from the character's active concepts (sorted), then its
  inventory items, whose gates may read `item.<field>`, each in
  declaration order. Raises if a gate can't be evaluated.
  """
  @spec in_effect(map(), Character.t(), map(), {String.t(), String.t()}) ::
          {[reported()], [reported()]}
  def in_effect(
        %LoadedSystem{} = system,
        %Character{} = character,
        resolved,
        {roll_id, concept_id}
      ) do
    system
    |> sources(character, resolved)
    |> Enum.flat_map(fn {key, item_fields} ->
      system.concept_metadata
      |> RollRules.modifiers(key, roll_id, concept_id)
      |> Enum.filter(&holds?(&1, {resolved, item_fields}, concept_id, roll_id))
    end)
    |> Enum.map(&Map.take(&1, [:kind, :value, :source, :situation]))
    |> Enum.split_with(&is_nil(&1.situation))
  end

  defp sources(system, character, resolved) do
    active =
      system
      |> Effects.active_concepts(character, resolved)
      |> Enum.sort()
      |> Enum.map(&{&1, %{}})

    items =
      for %InventoryItem{} = item <- character.inventory,
          InventoryItem.in_effect?(item, system),
          do:
            {{item.concept_type, item.concept_id},
             InventoryItem.fields(item, system.inventory_rules)}

    active ++ items
  end

  defp holds?(modifier, state, concept_id, roll_id) do
    target_when =
      modifier.target_when &&
        Expression.bind_concept(modifier.target_when, Vocabulary.target_variable(), concept_id)

    Enum.all?([modifier.when, target_when], &condition!(&1, state, modifier, roll_id))
  end

  defp condition!(formula, {resolved, item_fields}, modifier, roll_id) do
    case Evaluator.evaluate_condition(formula, resolved, item_fields) do
      {:ok, holds} ->
        holds

      {:error, reason} ->
        {type, id} = modifier.source

        raise "Roll modifier #{inspect(modifier.kind)} of #{type}('#{id}') couldn't be " <>
                "checked for roll #{inspect(roll_id)}: #{inspect(reason)}"
    end
  end

  @doc """
  Rolls `dice` with the applied modifiers.

  - Advantage rolls the dice twice and keeps the higher total,
    disadvantage the lower. Any of each cancel out to one roll, as the
    SRD has it.
  - Each die below the highest `reroll_below` value is rerolled once, and
    the new face stands.
  - Each die below the highest `minimum_die` value then counts as that
    value.
  - `crit_range` is the roll's own (`nil` for a roll without criticals),
    lowered by the lowest `crit_range` modifier. A critical reads the
    die's natural face: after a reroll, before a minimum.
  - Each `bonus_dice` and `penalty_dice` modifier's dice are rolled once,
    after advantage or disadvantage has kept a roll, and added to or taken
    from the total, the dropped roll's too. Every one applies, whatever
    its source. Rerolls and minimums don't touch them, and they don't
    affect a critical.

  `parts` are the roll's dice, each `%{dice: %Dice{}, type: label | nil}`
  (a roll's typed damage, such as `1d8` slashing and `2d6` fire), or
  `%{flat: n, type: label | nil}` for a fixed amount with no dice. A pool
  is every part, rolled once each: advantage keeps the higher pool,
  rerolls and minimums apply to every part's dice. A flat part is never
  rolled or doubled, and reports its amount as its `dice`.

  Returns the kept roll's `:rolls`, `:rolls_by_term`, `:rerolls` (as
  `%{from: face, to: face}`), `:parts` (`%{dice, type, rolls, total}` per
  part, `dice` in notation) and `:total` (the dice and any extra dice),
  with `:mode` (`:normal`, `:advantage` or `:disadvantage`), `:dropped`
  (the other roll's `:rolls`, `:rolls_by_term`, `:parts` and `:total`, or
  `nil`),
  `:critical` and `:extra_dice`: one `%{kind, dice, rolls, total, source}`
  per dice modifier, `total` negative for a penalty.

  `critical: true` makes the roll for a critical hit, decided by another
  roll (the attack): every part's dice and every dice modifier's dice are
  rolled twice over (`1d8` as `2d8`), and `:critical` reports it. Only for
  a roll without a crit range (`crit_range` `nil`), which would decide its
  own.
  """
  @spec roll(
          [%{dice: Dice.t(), type: term()} | %{flat: non_neg_integer(), type: term()}],
          [reported()],
          pos_integer() | nil,
          keyword()
        ) ::
          map()
  def roll(parts, applied, crit_range, opts \\ []) when is_list(parts) do
    given = Keyword.fetch(opts, :critical)
    double? = given == {:ok, true}
    parts = if double?, do: Enum.map(parts, &double_part/1), else: parts
    mode = mode(applied)
    settle = &settle(&1, &2, highest(applied, "reroll_below"), highest(applied, "minimum_die"))

    {kept, dropped} =
      mode
      |> pool_count()
      |> then(&for(_ <- 1..&1, do: roll_parts(parts, settle)))
      |> keep(mode)

    extra = extra_dice(applied, double?)
    extra_total = extra |> Enum.map(& &1.total) |> Enum.sum()

    kept
    |> Map.delete(:naturals)
    |> Map.merge(%{
      total: kept.total + extra_total,
      mode: mode,
      dropped:
        dropped &&
          dropped
          |> Map.take([:rolls, :rolls_by_term, :parts, :total])
          |> Map.update!(:total, &(&1 + extra_total)),
      critical:
        case given do
          {:ok, critical} -> critical
          :error -> critical(kept, crit_range(applied, crit_range))
        end,
      extra_dice: extra
    })
  end

  # Validation guarantees a dice modifier's value parses.
  defp extra_dice(applied, double?) do
    for %{kind: kind, value: notation, source: source} <- applied,
        kind in RollRules.dice_kinds() do
      {:ok, dice} = Dice.parse(notation)
      dice = if double?, do: double(dice), else: dice
      %{rolls: rolls, total: total} = Dice.roll(dice)
      sign = if kind == "penalty_dice", do: -1, else: 1
      %{kind: kind, dice: to_string(dice), rolls: rolls, total: sign * total, source: source}
    end
  end

  defp double_part(%{flat: _} = part), do: part
  defp double_part(part), do: %{part | dice: double(part.dice)}

  # A critical hit rolls the dice twice over; a modifier the dice carry
  # (`1d4+1`) is added once, as the SRD adds modifiers "as normal".
  defp double(%Dice{terms: terms} = dice),
    do: %{dice | terms: Enum.map(terms, fn {count, sides} -> {count * 2, sides} end)}

  defp mode(applied) do
    case {any_kind?(applied, "advantage"), any_kind?(applied, "disadvantage")} do
      {true, false} -> :advantage
      {false, true} -> :disadvantage
      _ -> :normal
    end
  end

  defp any_kind?(applied, kind), do: Enum.any?(applied, &(&1.kind == kind))

  defp pool_count(:normal), do: 1
  defp pool_count(_mode), do: 2

  defp values(applied, kind), do: for(%{kind: ^kind, value: v} <- applied, do: v)

  defp highest(applied, kind), do: applied |> values(kind) |> Enum.max(fn -> nil end)

  defp crit_range(_applied, nil), do: nil

  defp crit_range(applied, base),
    do: applied |> values("crit_range") |> Enum.min(fn -> base end) |> min(base)

  defp roll_parts(parts, settle) do
    rolled =
      Enum.map(parts, fn
        %{flat: amount, type: type} ->
          %{rolls: [], rolls_by_term: [], rerolls: [], naturals: [], total: amount}
          |> Map.merge(%{dice: Integer.to_string(amount), type: type})

        %{dice: dice, type: type} ->
          dice |> roll_pool(settle) |> Map.merge(%{dice: to_string(dice), type: type})
      end)

    %{
      rolls: Enum.flat_map(rolled, & &1.rolls),
      rolls_by_term: Enum.flat_map(rolled, & &1.rolls_by_term),
      rerolls: Enum.flat_map(rolled, & &1.rerolls),
      naturals: Enum.flat_map(rolled, & &1.naturals),
      total: rolled |> Enum.map(& &1.total) |> Enum.sum(),
      parts: Enum.map(rolled, &Map.take(&1, [:dice, :type, :rolls, :total]))
    }
  end

  defp roll_pool(%Dice{terms: terms, multiplier: multiplier, modifier: modifier}, settle) do
    by_term =
      Enum.map(terms, fn {count, sides} ->
        {"#{count}d#{sides}", Enum.map(roll_term(count, sides), &settle.(&1, sides))}
      end)

    dice = Enum.flat_map(by_term, fn {_notation, dice} -> dice end)
    rolls = Enum.map(dice, & &1.face)

    %{
      rolls: rolls,
      rolls_by_term:
        Enum.map(by_term, fn {notation, dice} ->
          %{dice: notation, rolls: Enum.map(dice, & &1.face)}
        end),
      rerolls: for(%{rerolled: {from, to}} <- dice, do: %{from: from, to: to}),
      naturals: Enum.map(dice, & &1.natural),
      total: Enum.sum(rolls) * multiplier + modifier
    }
  end

  defp roll_term(count, sides), do: Dice.roll(%Dice{terms: [{count, sides}]}).rolls

  # One die: rerolled once if below `reroll_below` (the new face stands,
  # however low), then raised to `minimum`.
  defp settle(face, sides, reroll_below, minimum) do
    {natural, rerolled} =
      if reroll_below && face < reroll_below do
        [new] = roll_term(1, sides)
        {new, {face, new}}
      else
        {face, nil}
      end

    %{natural: natural, face: max(natural, minimum || natural), rerolled: rerolled}
  end

  # Ties keep the first roll.
  defp keep([only], :normal), do: {only, nil}
  defp keep([a, b], :advantage), do: if(b.total > a.total, do: {b, a}, else: {a, b})
  defp keep([a, b], :disadvantage), do: if(b.total < a.total, do: {b, a}, else: {a, b})

  # Validation guarantees a roll with a crit range rolls one die.
  defp critical(_kept, nil), do: nil
  defp critical(%{naturals: [natural]}, range), do: natural >= range
end
