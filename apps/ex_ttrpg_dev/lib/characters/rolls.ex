defmodule ExTTRPGDev.Characters.Rolls do
  @moduledoc """
  Rolls: making one of a system's roll definitions for a concept of its
  target type, with the dice and bonus resolved from the character's state.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.roll!/4`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.Characters.RollModifiers
  alias ExTTRPGDev.RuleSystem.Dice
  alias ExTTRPGDev.RuleSystem.RollRules
  alias ExTTRPGDev.RuleSystem.Vocabulary
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  # Bound to an attribute for use in pattern-match positions; the name is
  # owned by ExTTRPGDev.RuleSystem.Vocabulary.
  @roll_type Vocabulary.roll_type()
  @bonus_from_key Vocabulary.bonus_from_key()
  @bonus_from_source Vocabulary.bonus_from_source()

  @doc """
  Makes one of the system's rolls for a concept of the roll's target type.

  See `ExTTRPGDev.Characters.roll!/5` for documentation.
  """
  def roll!(%LoadedSystem{} = system, %Character{} = character, {roll_id, concept_id}, opts) do
    roll_meta =
      case Map.fetch(system.concept_metadata, {@roll_type, roll_id}) do
        {:ok, meta} ->
          meta

        :error ->
          raise "No roll #{inspect(roll_id)} defined in system \"#{system.module.slug}\""
      end

    type_id = roll_meta["target_type"]

    unless Map.has_key?(system.concept_metadata, {type_id, concept_id}) do
      raise "Roll #{inspect(roll_id)} targets #{type_id} concepts, and " <>
              "\"#{type_id}('#{concept_id}')\" is not one in system \"#{system.module.slug}\""
    end

    check_critical_option!(roll_meta, roll_id, opts)
    check_source_option!(roll_meta, roll_id, opts)

    {_effects, resolved} = Effects.resolved_state!(system, character)
    make(system, {character, resolved}, {roll_id, concept_id}, opts)
  end

  defp check_critical_option!(roll_meta, roll_id, opts) do
    case {Keyword.fetch(opts, :critical), RollRules.crit_range(roll_meta)} do
      {:error, _range} ->
        :ok

      {{:ok, critical}, _range} when not is_boolean(critical) ->
        raise ArgumentError, "critical: must be true or false, got: #{inspect(critical)}"

      {{:ok, _critical}, nil} ->
        :ok

      {{:ok, _critical}, _range} ->
        raise ArgumentError,
              "Roll #{inspect(roll_id)} has a crit range, so it decides its own critical; " <>
                "critical: is for a roll made for one, such as damage"
    end
  end

  defp check_source_option!(roll_meta, roll_id, opts) do
    case {Keyword.fetch(opts, :source), roll_meta[@bonus_from_key]} do
      {:error, _from} ->
        :ok

      {{:ok, source}, _from} when not is_binary(source) ->
        raise ArgumentError, "source: must be a concept id, got: #{inspect(source)}"

      {{:ok, _source}, @bonus_from_source} ->
        :ok

      {{:ok, _source}, _from} ->
        raise ArgumentError,
              "Roll #{inspect(roll_id)} doesn't read its bonus from a source, so source: " <>
                "means nothing for it"
    end
  end

  @doc false
  # Makes roll `roll_id` for `concept_id` from the character's resolved
  # nodes, for roll!/5 and for a resource action that makes a roll. The
  # roll and the concept must exist, and `opts` checked.
  def make(system, {character, resolved}, {roll_id, concept_id}, opts \\ []) do
    roll_meta = Map.fetch!(system.concept_metadata, {@roll_type, roll_id})
    type_id = roll_meta["target_type"]
    source = bonus_source!(roll_meta, roll_id, {character, {type_id, concept_id}}, opts[:source])
    {bonus_type, bonus_id} = source || {type_id, concept_id}
    node = &fetch_node!(resolved, {bonus_type, bonus_id, &1}, roll_id)
    concept = {resolved, {type_id, concept_id}, system.concept_metadata}

    parts = roll_parts!(roll_meta, roll_id, concept)
    bonus = roll_bonus!(roll_meta, roll_id, node)

    {applied, situational} =
      RollModifiers.in_effect(system, character, resolved, {roll_id, concept_id})

    result =
      RollModifiers.roll(
        parts,
        applied,
        RollRules.crit_range(roll_meta),
        Keyword.take(opts, [:critical])
      )

    Map.merge(result, %{
      roll_id: roll_id,
      type_id: type_id,
      concept_id: concept_id,
      source: source,
      dice: Enum.map_join(result.parts, "+", & &1.dice),
      bonus: bonus,
      total: result.total + bonus,
      dropped: result.dropped && %{result.dropped | total: result.dropped.total + bonus},
      modifiers: Enum.map(applied, &Map.delete(&1, :situation)),
      situational: situational
    })
  end

  # The source a `bonus_from = "source"` roll reads its bonus from: that of
  # the character's held item of the target, the one from `wanted` (a
  # concept id) when the character holds the concept from more than one
  # source. `nil` for any other roll, which reads the target's own field.
  defp bonus_source!(
         %{@bonus_from_key => @bonus_from_source},
         roll_id,
         {character, target},
         wanted
       ) do
    {type_id, concept_id} = target

    sources =
      for %InventoryItem{concept_type: ^type_id, concept_id: ^concept_id, source: {_, _} = source} <-
            character.inventory,
          uniq: true,
          do: source

    pick_source!(
      sources,
      wanted,
      "Roll #{inspect(roll_id)} reads its bonus from the source of " <>
        "the character's #{type_id}('#{concept_id}'), but"
    )
  end

  defp bonus_source!(_roll_meta, _roll_id, _held, _wanted), do: nil

  defp pick_source!([], _wanted, says), do: raise("#{says} it holds none with a source")
  defp pick_source!([source], nil, _says), do: source

  defp pick_source!(sources, nil, says) do
    ids = Enum.map_join(sources, ", ", &elem(&1, 1))
    raise "#{says} it holds one from each of #{ids}: name one with source:"
  end

  defp pick_source!(sources, wanted, says) do
    Enum.find(sources, &match?({_, ^wanted}, &1)) ||
      raise "#{says} it holds none from #{inspect(wanted)}"
  end

  # A roll definition takes its dice either from fixed `dice` notation or
  # from `dice_field`: a node on the target concept whose resolved value is
  # dice (from `dice()` or a dice-valued mapping) or dice notation, or else
  # a metadata key holding dice notation or a list of typed entries
  # (`damages = [{dice = "1d8", type = "slashing"}]`), one part each.
  defp roll_parts!(%{"dice" => _, "dice_field" => _}, roll_id, _concept) do
    raise "Roll #{inspect(roll_id)} declares both \"dice\" and \"dice_field\"; use one"
  end

  defp roll_parts!(%{"dice_field" => field}, roll_id, {resolved, {type_id, id}, metadata}) do
    case Map.fetch(resolved, {type_id, id, field}) do
      {:ok, value} ->
        [%{dice: field_dice!(value, roll_id, field), type: nil}]

      :error ->
        metadata
        |> Map.get({type_id, id}, %{})
        |> Map.fetch(field)
        |> case do
          {:ok, value} ->
            metadata_parts!(value, roll_id, field)

          :error ->
            raise "Roll #{inspect(roll_id)} reads field #{inspect(field)}, " <>
                    "which concept \"#{type_id}('#{id}')\" does not have"
        end
    end
  end

  defp roll_parts!(%{"dice" => notation}, roll_id, _concept) do
    case Dice.parse(notation) do
      {:ok, dice} -> [%{dice: dice, type: nil}]
      {:error, message} -> raise "Roll #{inspect(roll_id)} has #{message}"
    end
  end

  defp roll_parts!(_roll_meta, roll_id, _concept) do
    raise "Roll #{inspect(roll_id)} declares neither \"dice\" nor \"dice_field\""
  end

  defp metadata_parts!([_ | _] = entries, roll_id, field) do
    Enum.map(entries, fn
      %{"dice" => notation} = entry ->
        field_part!(notation, entry["type"], {roll_id, field})

      other ->
        raise "Roll #{inspect(roll_id)} reads dice from field #{inspect(field)}, " <>
                "whose entry #{inspect(other)} has no \"dice\""
    end)
  end

  defp metadata_parts!(value, roll_id, field),
    do: [field_part!(value, nil, {roll_id, field})]

  # A whole number is flat damage with no dice: the SRD blowgun deals "1
  # piercing". It stays a part of its own rather than a `Dice` with no
  # terms, so every dice value keeps at least one die.
  defp field_part!(amount, type, _source) when is_integer(amount) and amount >= 0,
    do: %{flat: amount, type: type}

  defp field_part!(value, type, {roll_id, field} = source) when is_binary(value) do
    case Integer.parse(value) do
      {amount, ""} when amount >= 0 -> field_part!(amount, type, source)
      _ -> %{dice: field_dice!(value, roll_id, field), type: type}
    end
  end

  defp field_part!(value, type, {roll_id, field}),
    do: %{dice: field_dice!(value, roll_id, field), type: type}

  defp field_dice!(value, roll_id, field) do
    case Dice.parse(value) do
      {:ok, dice} ->
        dice

      {:error, _} ->
        raise "Roll #{inspect(roll_id)} reads dice from field #{inspect(field)}, " <>
                "which resolved to #{inspect(value)} rather than dice"
    end
  end

  # `bonus_field` is optional: a damage pool such as Sneak Attack has no
  # bonus beyond what its dice already carry.
  defp roll_bonus!(%{"bonus_field" => field}, roll_id, node) do
    case node.(field) do
      bonus when is_number(bonus) ->
        bonus

      other ->
        raise "Roll #{inspect(roll_id)} reads its bonus from field #{inspect(field)}, " <>
                "which resolved to #{inspect(other)} rather than a number"
    end
  end

  defp roll_bonus!(_roll_meta, _roll_id, _node), do: 0

  defp fetch_node!(resolved, {type_id, concept_id, field} = key, roll_id) do
    case Map.fetch(resolved, key) do
      {:ok, value} ->
        value

      :error ->
        raise "Roll #{inspect(roll_id)} reads field #{inspect(field)}, " <>
                "which concept \"#{type_id}('#{concept_id}')\" does not have"
    end
  end
end
