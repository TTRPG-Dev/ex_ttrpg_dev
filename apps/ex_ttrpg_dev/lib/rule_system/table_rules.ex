defmodule ExTTRPGDev.RuleSystem.TableRules do
  @moduledoc """
  Reads and validates a system's random tables (see "Random tables"
  below). Rolling on one and answering a table choice is
  `ExTTRPGDev.Characters.roll_table/2` and `resolve_table_choice/5`.

  `validate/1` runs when the graph is built, so a table whose dice can't
  name every entry fails the load instead of a roll at the table. The
  readers assume validated metadata.

  ## Random tables

  Concepts of the reserved `"table"` type are random tables: a
  background's personality traits, ideals, bonds and flaws, trinkets,
  madness. Keys:

  - `"dice"` *(dice notation, required)* — what to roll, e.g. `"1d8"`. No
    multiplier: a multiplied roll skips totals, so some entries could
    never come up.
  - `"entries"` *(list, required)* — one entry per possible total, in
    order from the dice's lowest total (a d8 table has 8 entries, the
    first for a 1; a 2d6 table has 11, the first for a 2). An entry is
    text, or `{type = type_id, id = concept_id}` naming a concept. Within
    one table, a concept ID may name only one type.

  ```toml
  [table.acolyte_bond]
  dice = "1d6"
  entries = ["I would die to recover an ancient relic of my faith...", "..."]
  ```

  A concept's choice rolls on a table when its `type` is `"table"`:

  - `"table"` *(string: table concept ID, required)* — the table to roll on.
  - `"allow_custom_text"` *(boolean, optional)* — the player may answer
    with their own words instead of an entry. Defaults to `false`.

  ```toml
  [background.acolyte.choices.bond]
  type = "table"
  table = "acolyte_bond"
  allow_custom_text = true
  ```

  A table choice may not have `options`, `grants_to`, `contributes_field`
  or `contributes_value`. It's answered with
  `ExTTRPGDev.Characters.resolve_table_choice/5` (roll, pick an entry, or
  write text). A text answer is stored on the character's decision
  verbatim; a concept entry is selected like any chosen concept, so its
  `contributes` apply and its own choices are followed. So a table may not
  have a concept entry that leads back to the concept rolling on it,
  whether directly or through that entry's own choices.

  `"entries"` means nothing on other concept types; finding it there
  fails the load (see `ExTTRPGDev.RuleSystem.FieldRules`).
  Mistakes in a table fail the load with `{:invalid_table, message}`, and
  in a table choice with `{:invalid_table_choice, message}`.
  """

  alias ExTTRPGDev.RuleSystem.{Dice, Selections, Vocabulary}

  @table_type Vocabulary.table_type()

  @typedoc """
  A table entry: text, or a reference to a concept, which a character who
  gets it selects.
  """
  @type entry :: {:text, String.t()} | {:concept, type_id :: String.t(), id :: String.t()}

  @typedoc "An entry with the roll that lands on it."
  @type row :: %{roll: integer(), entry: entry()}

  @doc """
  Checks every table's `dice` and `entries`.

  Returns `:ok`, or `{:error, {:invalid_table, message}}` for the first
  problem found.
  """
  @spec validate(map()) :: :ok | {:error, {:invalid_table, String.t()}}
  def validate(concept_metadata) do
    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, fn
      {{@table_type, id}, meta} -> check_table(id, meta, concept_metadata)
      _ -> nil
    end)
  end

  @doc "A table's dice."
  @spec dice(map()) :: Dice.t()
  def dice(meta), do: Dice.parse!(meta["dice"])

  @doc """
  A table's rows in roll order: each entry with the roll that lands on it.
  The first entry is the lowest roll the dice can make.
  """
  @spec rows(map()) :: [row()]
  def rows(meta) do
    {low, _high} = roll_range(dice(meta))

    meta["entries"]
    |> Enum.map(&parse_entry/1)
    |> Enum.with_index(low)
    |> Enum.map(fn {entry, roll} -> %{roll: roll, entry: entry} end)
  end

  @doc "The entry a roll of `roll` lands on, or `nil` when no entry does."
  @spec entry_for_roll(map(), integer()) :: entry() | nil
  def entry_for_roll(meta, roll) do
    Enum.find_value(rows(meta), fn row -> if row.roll == roll, do: row.entry end)
  end

  @doc """
  The type of the concept entry with ID `id` in a table, or `nil` when the
  table has no such entry. Validation guarantees an ID names one type per
  table, so a decision's selection is enough to find the concept.
  """
  @spec concept_entry_type(map(), String.t()) :: String.t() | nil
  def concept_entry_type(meta, id) do
    Enum.find_value(meta["entries"], fn
      %{"type" => type, "id" => ^id} -> type
      _ -> nil
    end)
  end

  @doc "Whether a choice definition is answered from a table (`type = \"table\"`)."
  @spec table_choice?(map()) :: boolean()
  def table_choice?(choice_def), do: choice_def["type"] == @table_type

  @doc """
  The concept a decision for a choice selects, as `{type_id, concept_id}`,
  or `nil` when it selects none: a decision answered with text. A table
  choice's selection is a concept entry, whose type comes from the table.
  """
  @spec selected_concept(map(), String.t() | nil, map()) :: {String.t(), String.t()} | nil
  def selected_concept(_choice_def, nil, _concept_metadata), do: nil

  def selected_concept(%{"type" => @table_type, "table" => table_id}, selection, concept_metadata) do
    case concept_metadata[{@table_type, table_id}] do
      nil -> nil
      meta -> if type = concept_entry_type(meta, selection), do: {type, selection}
    end
  end

  def selected_concept(%{"type" => type}, selection, _concept_metadata), do: {type, selection}

  @doc """
  The first concept entry of table `table_id` that leads back to `scope`,
  either because it is `scope` or because `scope` can be selected again
  through the choices of the concepts it reaches. Returns
  `{type_id, concept_id}`, or `nil` when no entry does.

  A choice on `scope` that rolls on such a table could select its own
  concept again, so `ExTTRPGDev.RuleSystem.Graph` rejects it. The
  metadata doesn't have to be validated yet: malformed choices and
  unknown tables just lead nowhere. Choice filters read each type's
  level field from `level_fields` (`RuleModule.level_fields/1`).
  """
  @spec entry_leading_back(
          map(),
          String.t(),
          {String.t(), String.t()},
          %{String.t() => String.t()}
        ) :: {String.t(), String.t()} | nil
  def entry_leading_back(concept_metadata, table_id, scope, level_fields) do
    concept_metadata
    |> Map.get({@table_type, table_id})
    |> concept_entries()
    |> Enum.find(&reaches?({concept_metadata, level_fields}, [&1], scope, %{}))
  end

  # Breadth-first over the concepts each choice can select. `seen` (keys
  # of a map) makes a cycle that doesn't pass through `target` still end.
  # `content` is the concept metadata and the types' level fields.
  defp reaches?(_content, [], _target, _seen), do: false
  defp reaches?(_content, [target | _], target, _seen), do: true

  defp reaches?({metadata, level_fields} = content, [key | rest], target, seen) do
    if Map.has_key?(seen, key),
      do: reaches?(content, rest, target, seen),
      else:
        reaches?(
          content,
          rest ++ Selections.choice_targets(metadata, key, level_fields),
          target,
          Map.put(seen, key, true)
        )
  end

  defp concept_entries(%{"entries" => entries}) when is_list(entries),
    do: for(%{"type" => type, "id" => id} <- entries, do: {type, id})

  defp concept_entries(_meta), do: []

  defp parse_entry(text) when is_binary(text), do: {:text, text}
  defp parse_entry(%{"type" => type, "id" => id}), do: {:concept, type, id}

  # The lowest and highest totals. Every total in between is reachable
  # (each die adds 1 to `sides`), so a table needs one entry per total.
  defp roll_range(%Dice{terms: terms, modifier: modifier}) do
    low = terms |> Enum.map(fn {count, _sides} -> count end) |> Enum.sum()
    high = terms |> Enum.map(fn {count, sides} -> count * sides end) |> Enum.sum()
    {low + modifier, high + modifier}
  end

  defp check_table(id, meta, concept_metadata) do
    path = "#{@table_type}('#{id}')"

    with {:ok, dice} <- check_dice(path, meta["dice"]),
         {:ok, entries} <- check_entries_list(path, meta["entries"]),
         :ok <- check_each_entry(path, entries, concept_metadata),
         :ok <- check_unambiguous_ids(path, entries),
         :ok <- check_entry_count(path, dice, entries) do
      nil
    else
      {:error, message} -> {:error, {:invalid_table, message}}
    end
  end

  defp check_dice(path, nil), do: {:error, "#{path} needs dice, e.g. dice = \"1d8\""}

  defp check_dice(path, notation) when is_binary(notation) do
    case Dice.parse(notation) do
      {:ok, %Dice{multiplier: 1} = dice} ->
        {:ok, dice}

      # A multiplied roll skips totals (5d4*10 is never 51), so some
      # entries could never be rolled.
      {:ok, _dice} ->
        {:error, "#{path}.dice can't have a multiplier, got: #{inspect(notation)}"}

      {:error, reason} ->
        {:error, "#{path}.dice is invalid: #{reason}"}
    end
  end

  defp check_dice(path, other),
    do: {:error, "#{path}.dice must be dice notation, got: #{inspect(other)}"}

  defp check_entries_list(_path, [_ | _] = entries), do: {:ok, entries}

  defp check_entries_list(path, other),
    do: {:error, "#{path}.entries must be a non-empty list, got: #{inspect(other)}"}

  defp check_each_entry(path, entries, concept_metadata) do
    entries
    |> Enum.with_index(1)
    |> Enum.find_value(:ok, fn {entry, n} ->
      check_entry("#{path}.entries[#{n}]", entry, concept_metadata)
    end)
  end

  defp check_entry(path, text, _concept_metadata) when is_binary(text) do
    if String.trim(text) == "", do: {:error, "#{path} is blank"}
  end

  # A non-string type or ID can't name a concept either, so the lookup
  # covers it.
  defp check_entry(path, %{"type" => type, "id" => id} = entry, concept_metadata)
       when map_size(entry) == 2 do
    unless Map.has_key?(concept_metadata, {type, id}),
      do: {:error, "#{path} names #{type}('#{id}'), which isn't defined"}
  end

  defp check_entry(path, other, _concept_metadata) do
    {:error, "#{path} must be text or {type = \"...\", id = \"...\"}, got: #{inspect(other)}"}
  end

  # A decision records only the selected concept's ID, so its type is
  # found from the table. One ID naming two types would make that
  # ambiguous.
  defp check_unambiguous_ids(path, entries) do
    entries
    |> Enum.flat_map(fn
      %{"type" => type, "id" => id} -> [{id, type}]
      _ -> []
    end)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.find_value(:ok, fn
      {_id, [_type]} ->
        nil

      {id, types} ->
        {:error,
         "#{path}.entries name #{inspect(id)} as more than one type " <>
           "(#{Enum.join(types, ", ")}); a table's concept IDs must be unique"}
    end)
  end

  defp check_entry_count(path, dice, entries) do
    {low, high} = roll_range(dice)
    expected = high - low + 1

    if length(entries) == expected do
      :ok
    else
      {:error,
       "#{path} rolls #{dice} (#{low}-#{high}), which needs #{expected} entries, " <>
         "got #{length(entries)}"}
    end
  end
end
