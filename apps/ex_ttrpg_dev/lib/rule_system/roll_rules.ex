defmodule ExTTRPGDev.RuleSystem.RollRules do
  @moduledoc """
  Reads and validates a system's rolls and the roll modifiers concepts
  declare (both below). How a roll is made, and what it reports, is
  `ExTTRPGDev.Characters.roll!/5`.

  `validate/3` runs when the graph is built, so a roll without a target
  type, a crit range that can't be read off the roll's dice, a modifier naming a roll the system doesn't
  define, or a gate reading a node that doesn't exist fails the load
  instead of a roll at the table. The readers assume validated metadata.

  ## Keys on `"roll"` concepts

  - `"target_type"` *(string: concept type ID, required)* — the concept type
    this roll definition targets. It must be a type the system has concepts
    of; otherwise the load fails with `{:error, {:invalid_roll, message}}`.
  - `"dice"` *(string)* — fixed dice notation (e.g. `"d8"`, `"2d6+1"`); see
    `ExTTRPGDev.RuleSystem.Dice`. Exclusive with `"dice_field"`.
  - `"dice_field"` *(string: field name)* — the field on the target concept
    holding the dice to roll. A node's resolved value is a dice value (from
    `dice(...)` or a dice-valued mapping) or dice notation. Without a node,
    the concept's metadata under that key is read: dice notation, or a list
    of typed entries `{dice = notation, type = label}` (a weapon's
    `damages = [{dice = "1d8", type = "slashing"}]`), each rolled as its
    own part. The library passes `type` through without reading it. A
    whole number in metadata (`dice = "1"`, the blowgun's "1 piercing") is
    flat damage: a part with no dice, never rerolled or doubled.
    Exclusive with `"dice"`.
  - `"bonus_field"` *(string: node field name, optional)* — the field on the target
    concept that holds a numeric roll bonus. Without it the bonus is 0.
  - `"bonus_from"` *(`"source"`, optional)* — reads `"bonus_field"` from the
    source of the character's held item of the target instead (see
    `ExTTRPGDev.Characters.InventoryItem`): a spell attack uses
    `class('wizard').spell_attack_bonus` for a spell the character learned
    as a wizard, and `race('high_elf').spell_attack_bonus` for a high elf's
    cantrip. The roll is made for a held item, so its `"target_type"` must
    be an inventory type, and it needs a `"bonus_field"`; otherwise the load
    fails with `{:error, {:invalid_roll, message}}`. Which item, when the
    character holds the concept from more than one source, is the caller's
    to say (`source:` in `ExTTRPGDev.Characters.roll!/5`).
  - `"crit_range"` *(integer, optional)* — the lowest natural face of the roll's
    die that is a critical (`20` for a natural 20). Only a roll with fixed
    `"dice"` of one die (`"1d20"`) may have one, from 1 to its sides; otherwise
    the load fails with `{:error, {:invalid_roll, message}}`. A roll without
    one reports no criticals.

  ## Roll modifiers

  `"roll_modifiers"` *(list of tables, optional, any concept type)* — changes
  to how a roll is made, rather than additions to a node, so separate from
  `contributes`. They apply to the character's rolls while the concept is
  active, or while the character carries it, for an inventory item. Each
  entry has:

  - `"roll"` *(required)* — the roll ID it affects, a list of them, or `"*"`
    for every roll the system defines.
  - `"kind"` *(required)* — one of:
    - `"advantage"` / `"disadvantage"` — no `"value"`.
    - `"reroll_below"` — rerolls each die below `"value"` once.
    - `"minimum_die"` — each die below `"value"` counts as `"value"`.
    - `"crit_range"` — lowers the roll's `"crit_range"` to `"value"`. A roll
      it names must have a `"crit_range"`; with `"*"` it affects only the
      rolls that do.
    - `"bonus_dice"` / `"penalty_dice"` — rolls `"value"`, dice notation
      (`"1d4"`), and adds it to the roll's total or takes it away (bless,
      bane). The dice are rolled once, after advantage or disadvantage
      keeps a roll; rerolls and minimums don't touch them, and they never
      make a critical. Every one in effect applies: two sources add two
      dice.

    `"value"` is a whole number of at least 1, or dice notation rolling at
    least one die for the dice kinds.

  Four optional keys narrow it, each with one job:

  - `"target"` *(concept ID or list)* — the concepts of the rolls' target
    type it affects (`"stealth"`); without it, all of them. Each must be a
    concept of every named roll's target type, so not with `"*"`.
  - `"when"` *(formula)* — a gate over the character, as on an effect. On a
    concept of an inventory type it may read `item.<field>` (`"item.equipped"`),
    for a field of that type's schema; anywhere else `item.` fails the load.
  - `"target_when"` *(formula)* — a gate evaluated for the concept being
    rolled for, bound to `target` in reference position
    (`"skill(target).proficiency >= 1"`). Checked at load for every concept
    it can be evaluated for.
  - `"situation"` *(text)* — not evaluated: a modifier with one only applies
    in a situation the caller has to judge ("against being frightened").

  `ExTTRPGDev.Characters.roll!/4` applies the modifiers in effect without a
  situation and reports the situational ones.

  Mistakes fail the load with `{:error, {:invalid_roll_modifier, message}}`:
  an unknown key, kind or roll, a missing or misplaced `"value"`, a target
  that isn't a concept of the roll's target type, or a gate that doesn't
  parse, reads a node that doesn't exist, or reads an item field the
  concept's items don't have.
  """

  alias ExTTRPGDev.RuleSystem.{Dice, Expression, Vocabulary}

  @roll_type Vocabulary.roll_type()
  @crit_range_key Vocabulary.crit_range_key()
  @bonus_from_key Vocabulary.bonus_from_key()
  @bonus_from_source Vocabulary.bonus_from_source()
  @modifiers_key Vocabulary.roll_modifiers_key()
  @all_rolls Vocabulary.all_rolls()

  @unvalued_kinds ~w(advantage disadvantage)
  @valued_kinds ~w(reroll_below minimum_die crit_range)
  @dice_kinds ~w(bonus_dice penalty_dice)
  @entry_keys ~w(roll kind value target when target_when situation)
  @item_ref ~r/item\.(\w+)/

  @typedoc """
  A roll modifier as declared, with the concept that declares it. `value`
  is `nil` for `advantage` and `disadvantage`, and dice notation for
  `bonus_dice` and `penalty_dice`; `targets` is `nil` when the modifier
  doesn't name its targets.
  """
  @type modifier :: %{
          source: {String.t(), String.t()},
          rolls: :all | [String.t()],
          kind: String.t(),
          value: pos_integer() | String.t() | nil,
          targets: [String.t()] | nil,
          when: String.t() | nil,
          target_when: String.t() | nil,
          situation: String.t() | nil
        }

  @doc """
  The kinds a roll modifier may have.

      iex> ExTTRPGDev.RuleSystem.RollRules.kinds()
      ["advantage", "disadvantage", "reroll_below", "minimum_die", "crit_range", "bonus_dice", "penalty_dice"]

  """
  @spec kinds() :: [String.t()]
  def kinds, do: @unvalued_kinds ++ @valued_kinds ++ @dice_kinds

  @doc """
  The kinds whose value is dice, rolled and added to (`bonus_dice`) or
  taken from (`penalty_dice`) a roll's total.
  """
  @spec dice_kinds() :: [String.t()]
  def dice_kinds, do: @dice_kinds

  @doc """
  Checks every roll's `target_type` and `crit_range`, then every concept's `roll_modifiers`
  against the system's rolls, concepts and nodes.

  `item_fields` maps each inventory type to its schema's field names: a gate
  may read `item.<field>` only on a concept of an inventory type, for a field
  of that type's schema, as that's the only place a roll has item fields.

  Returns `:ok`, `{:error, {:invalid_roll, message}}` or
  `{:error, {:invalid_roll_modifier, message}}` for the first problem found.
  """
  @spec validate(map(), map(), %{optional(String.t()) => [String.t()]}) ::
          :ok | {:error, {:invalid_roll | :invalid_roll_modifier, String.t()}}
  def validate(concept_metadata, nodes, item_fields \\ %{}) do
    sorted = Enum.sort(concept_metadata)

    types = MapSet.new(concept_metadata, fn {{type, _id}, _meta} -> type end)
    known = %{types: types, item_types: Map.keys(item_fields)}

    with :ok <- Enum.find_value(sorted, :ok, &check_roll(&1, known)) do
      Enum.find_value(sorted, :ok, &check_modifiers(&1, concept_metadata, {nodes, item_fields}))
    end
  end

  # -- rolls ------------------------------------------------------------------

  defp check_roll({{@roll_type, id}, meta}, known) do
    problem =
      target_type_problem(meta, known.types) || crit_range_key_problem(meta) ||
        bonus_from_problem(meta, known.item_types)

    case problem do
      nil -> nil
      message -> {:error, {:invalid_roll, "roll #{inspect(id)} #{message}"}}
    end
  end

  defp check_roll(_entry, _known), do: nil

  # A bonus read from a held item's source needs a field to read and an
  # item to hold, so a target type that's an inventory type.
  defp bonus_from_problem(%{@bonus_from_key => @bonus_from_source} = meta, item_types) do
    cond do
      not Map.has_key?(meta, "bonus_field") ->
        "#{@bonus_from_key} needs a bonus_field to read from the source"

      meta["target_type"] not in item_types ->
        "#{@bonus_from_key} = \"source\" needs an inventory type as its target_type, " <>
          "got: #{inspect(meta["target_type"])}"

      true ->
        nil
    end
  end

  defp bonus_from_problem(%{@bonus_from_key => other}, _item_types),
    do: "#{@bonus_from_key} must be \"source\", got: #{inspect(other)}"

  defp bonus_from_problem(_meta, _item_types), do: nil

  # A roll is made for a concept of its target type, and rolled actions and
  # modifiers look the target type's concepts up, so a roll whose type has
  # none can never be made.
  defp target_type_problem(%{"target_type" => type}, types) do
    unless MapSet.member?(types, type),
      do: "target_type must be a concept type the system has concepts of, got: #{inspect(type)}"
  end

  defp target_type_problem(_meta, _types), do: "needs a target_type"

  defp crit_range_key_problem(%{@crit_range_key => range} = meta) do
    case crit_range_problem(range, meta) do
      nil -> nil
      message -> "#{@crit_range_key} #{message}"
    end
  end

  defp crit_range_key_problem(_meta), do: nil

  # A critical is read off one die's natural face, so the roll must be one
  # fixed die: with `dice_field` the dice aren't known until the roll.
  defp crit_range_problem(range, %{"dice" => notation}) do
    case Dice.parse(notation) do
      {:ok, %Dice{terms: [{1, sides}], multiplier: 1}} ->
        unless is_integer(range) and range in 1..sides,
          do: "must be a whole number from 1 to #{sides}, got: #{inspect(range)}"

      _ ->
        "needs the roll's \"dice\" to be one die, such as \"1d20\", got: #{inspect(notation)}"
    end
  end

  defp crit_range_problem(_range, _meta),
    do: "needs fixed \"dice\" of one die, such as \"1d20\""

  # -- modifiers --------------------------------------------------------------

  # Gates are checked with `ctx`: the nodes, the concept's type and, for an
  # inventory type, its item fields (`nil` otherwise).
  defp check_modifiers({{type, id}, %{@modifiers_key => entries}}, metadata, {nodes, item_fields}) do
    path = "#{type}('#{id}').#{@modifiers_key}"
    ctx = %{nodes: nodes, type: type, item_fields: Map.get(item_fields, type)}

    if is_list(entries) do
      entries
      |> Enum.with_index(1)
      |> Enum.find_value(&check_numbered(&1, path, metadata, ctx))
    else
      {:error, {:invalid_roll_modifier, "#{path} must be a list of tables"}}
    end
  end

  defp check_modifiers(_entry, _metadata, _ctx), do: nil

  defp check_numbered({entry, n}, path, metadata, ctx) do
    case check_modifier(entry, metadata, ctx) do
      nil -> nil
      message -> {:error, {:invalid_roll_modifier, "#{path} entry #{n} #{message}"}}
    end
  end

  defp check_modifier(entry, metadata, ctx) when is_map(entry) do
    with nil <- unknown_keys(entry),
         {:ok, rolls} <- entry_rolls(entry, metadata),
         nil <- kind_problem(entry, rolls, metadata),
         {:ok, targets} <- entry_targets(entry, rolls, metadata),
         nil <- situation_problem(entry),
         nil <- when_problem(entry, ctx) do
      target_when_problem(entry, targets, ctx)
    else
      {:error, message} -> message
      message -> message
    end
  end

  defp check_modifier(entry, _metadata, _ctx), do: "must be a table, got: #{inspect(entry)}"

  defp unknown_keys(entry) do
    case Map.keys(entry) -- @entry_keys do
      [] -> nil
      keys -> "has unknown keys #{inspect(Enum.sort(keys))}"
    end
  end

  # The roll IDs an entry names: every roll the system defines for "*".
  defp entry_rolls(%{"roll" => @all_rolls}, metadata), do: {:ok, all_roll_ids(metadata)}
  defp entry_rolls(%{"roll" => id}, metadata) when is_binary(id), do: named_rolls([id], metadata)
  defp entry_rolls(%{"roll" => [_ | _] = ids}, metadata), do: named_rolls(ids, metadata)

  defp entry_rolls(entry, _metadata),
    do:
      {:error,
       "\"roll\" must be a roll ID, a list of them or #{inspect(@all_rolls)}, " <>
         "got: #{inspect(entry["roll"])}"}

  defp named_rolls(ids, metadata) do
    cond do
      not Enum.all?(ids, &is_binary/1) ->
        {:error, "\"roll\" must list roll IDs, got: #{inspect(ids)}"}

      missing = Enum.find(ids, &(not Map.has_key?(metadata, {@roll_type, &1}))) ->
        {:error, "names roll #{inspect(missing)}, which the system doesn't define"}

      true ->
        {:ok, ids}
    end
  end

  defp kind_problem(%{"kind" => kind} = entry, _rolls, _metadata) when kind in @unvalued_kinds do
    if Map.has_key?(entry, "value"), do: "of kind #{inspect(kind)} takes no \"value\""
  end

  defp kind_problem(%{"kind" => kind} = entry, rolls, metadata) when kind in @valued_kinds do
    value = entry["value"]

    if is_integer(value) and value >= 1,
      do: crit_range_roll_problem(entry, rolls, metadata),
      else:
        "of kind #{inspect(kind)} needs a whole number \"value\" of at least 1, " <>
          "got: #{inspect(value)}"
  end

  # Fixed notation only: a formula's dice aren't known until it's
  # evaluated, and none of the SRD's cases (bless, bane) needs one.
  defp kind_problem(%{"kind" => kind} = entry, _rolls, _metadata) when kind in @dice_kinds do
    value = entry["value"]

    case is_binary(value) && Dice.parse(value) do
      {:ok, %Dice{terms: [_ | _] = terms}} ->
        unrolled_dice_problem(kind, value, terms)

      _ ->
        "of kind #{inspect(kind)} needs dice notation as its \"value\", such as \"1d4\", " <>
          "got: #{inspect(value)}"
    end
  end

  defp kind_problem(entry, _rolls, _metadata),
    do: "\"kind\" must be one of #{inspect(kinds())}, got: #{inspect(entry["kind"])}"

  defp unrolled_dice_problem(kind, value, terms) do
    unless Enum.all?(terms, fn {count, _sides} -> count >= 1 end),
      do: "of kind #{inspect(kind)} must roll at least one of each die, got: #{inspect(value)}"
  end

  # A crit range modifier on every roll ("*") affects only the rolls that
  # have a crit range; one naming a roll without a crit range is a mistake.
  defp crit_range_roll_problem(%{"kind" => "crit_range", "roll" => roll}, rolls, metadata)
       when roll != @all_rolls do
    case Enum.find(rolls, &(not crit_roll?(metadata, &1))) do
      nil -> nil
      id -> "lowers the crit range of roll #{inspect(id)}, which has no #{@crit_range_key}"
    end
  end

  defp crit_range_roll_problem(_entry, _rolls, _metadata), do: nil

  # The concepts the modifier can be rolled for, as `{type, id}`: those
  # `target` names, or every concept of the rolls' target types. A named
  # target must be a concept of every roll's target type, so `target`
  # can't go with "*".
  defp entry_targets(%{"target" => _, "roll" => @all_rolls}, _rolls, _metadata),
    do: {:error, "names a \"target\", which a modifier on every roll (\"*\") can't"}

  defp entry_targets(%{"target" => target}, rolls, metadata) do
    ids = List.wrap(target)

    if ids != [] and Enum.all?(ids, &is_binary/1) do
      named_targets(ids, target_types(rolls, metadata), metadata)
    else
      {:error, "\"target\" must be a concept ID or a list of them, got: #{inspect(target)}"}
    end
  end

  defp entry_targets(_entry, rolls, metadata) do
    types = target_types(rolls, metadata)
    {:ok, for({{type, id}, _} <- metadata, type in types, do: {type, id})}
  end

  defp named_targets(ids, types, metadata) do
    missing =
      for type <- types, id <- ids, not Map.has_key?(metadata, {type, id}), do: {type, id}

    case missing do
      [] ->
        {:ok, for(type <- types, id <- ids, do: {type, id})}

      [{type, id} | _] ->
        {:error, "names target #{inspect(id)}, which isn't a #{type} concept"}
    end
  end

  defp target_types(rolls, metadata),
    do: rolls |> Enum.map(&metadata[{@roll_type, &1}]["target_type"]) |> Enum.uniq()

  defp situation_problem(%{"situation" => text}) when not is_binary(text) or text == "",
    do: "\"situation\" must be text, got: #{inspect(text)}"

  defp situation_problem(_entry), do: nil

  defp when_problem(%{"when" => formula}, ctx), do: formula_problem("when", formula, ctx)
  defp when_problem(_entry, _ctx), do: nil

  # Checked once per concept it will be evaluated for, bound as it will be
  # then: a reference that exists for one target may not for another.
  defp target_when_problem(%{"target_when" => formula}, targets, ctx)
       when is_binary(formula) do
    targets
    |> Enum.map(fn {_type, id} -> id end)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.find_value(fn target ->
      bound = Expression.bind_concept(formula, Vocabulary.target_variable(), target)

      case formula_problem("target_when", bound, ctx) do
        nil -> nil
        message -> "#{message} for target #{inspect(target)}"
      end
    end)
  end

  defp target_when_problem(%{"target_when" => formula}, _targets, ctx),
    do: formula_problem("target_when", formula, ctx)

  defp target_when_problem(_entry, _targets, _ctx), do: nil

  # `item.<field>` isn't a node reference: it's substituted at the roll
  # from the inventory item declaring the modifier, so here it stands in
  # as a number for parsing.
  defp formula_problem(key, formula, ctx) when is_binary(formula) do
    case Expression.parse(Regex.replace(@item_ref, formula, "1")) do
      {:ok, _ast} ->
        item_ref_problem(key, formula, ctx) || node_ref_problem(key, formula, ctx)

      {:error, {:parse_error, message}} ->
        "#{inspect(key)} #{inspect(formula)} doesn't parse: #{message}"
    end
  end

  defp formula_problem(key, formula, _ctx),
    do: "#{inspect(key)} must be a formula string, got: #{inspect(formula)}"

  defp node_ref_problem(key, formula, %{nodes: nodes}) do
    case Enum.find(Expression.extract_refs(formula), &(not Map.has_key?(nodes, &1))) do
      nil ->
        nil

      {type_id, concept_id, field} ->
        "#{inspect(key)} reads #{type_id}('#{concept_id}').#{field}, which isn't a node"
    end
  end

  # Only an inventory item's modifier is evaluated with item fields, and
  # only those of its type's schema are sure to be there.
  defp item_ref_problem(key, formula, %{type: type, item_fields: item_fields}) do
    @item_ref
    |> Regex.scan(formula, capture: :all_but_first)
    |> Enum.find_value(fn [field] ->
      cond do
        item_fields == nil ->
          "#{inspect(key)} reads item.#{field}, but #{type} isn't an inventory type, " <>
            "so its concepts are never items"

        field not in item_fields ->
          "#{inspect(key)} reads item.#{field}, which isn't a field of #{type} items"

        true ->
          nil
      end
    end)
  end

  # -- readers ----------------------------------------------------------------

  @doc """
  The crit range of a roll's metadata: the lowest natural face of its one
  die that is a critical, or `nil` for a roll without criticals.
  """
  @spec crit_range(map()) :: pos_integer() | nil
  def crit_range(roll_meta), do: Map.get(roll_meta, @crit_range_key)

  @doc "Every roll ID the system defines, sorted."
  @spec all_roll_ids(map()) :: [String.t()]
  def all_roll_ids(concept_metadata) do
    concept_metadata
    |> Enum.flat_map(fn
      {{@roll_type, id}, _meta} -> [id]
      _ -> []
    end)
    |> Enum.sort()
  end

  defp crit_roll?(concept_metadata, id),
    do: concept_metadata |> Map.get({@roll_type, id}, %{}) |> crit_range() != nil

  @doc """
  The roll modifiers concept `key` declares that can affect roll `roll_id`
  for concept `target_id`, in declaration order: those naming the roll
  (or `"*"`) and, if they name targets, the concept. A crit range
  modifier on every roll (`"*"`) leaves out the rolls without a crit
  range. `when` and `target_when` aren't evaluated.
  """
  @spec modifiers(map(), {String.t(), String.t()}, String.t(), String.t()) :: [modifier()]
  def modifiers(concept_metadata, {_type, _id} = key, roll_id, target_id) do
    concept_metadata
    |> Map.get(key, %{})
    |> Map.get(@modifiers_key, [])
    |> Enum.map(&to_modifier(&1, key))
    |> Enum.filter(&affects?(&1, roll_id, target_id, concept_metadata))
  end

  defp to_modifier(entry, source) do
    %{
      source: source,
      rolls: if(entry["roll"] == @all_rolls, do: :all, else: List.wrap(entry["roll"])),
      kind: entry["kind"],
      value: entry["value"],
      targets: entry["target"] && List.wrap(entry["target"]),
      when: entry["when"],
      target_when: entry["target_when"],
      situation: entry["situation"]
    }
  end

  defp affects?(modifier, roll_id, target_id, metadata) do
    affects_roll?(modifier, roll_id, metadata) and
      (modifier.targets == nil or target_id in modifier.targets)
  end

  defp affects_roll?(%{rolls: :all, kind: "crit_range"}, roll_id, metadata),
    do: crit_roll?(metadata, roll_id)

  defp affects_roll?(%{rolls: :all}, _roll_id, _metadata), do: true
  defp affects_roll?(%{rolls: ids}, roll_id, _metadata), do: roll_id in ids
end
