defmodule ExTTRPGDev.RuleSystem.ProgressionRules do
  @moduledoc """
  Reads and validates the selection-progression keys below. The rest of a
  `character_progression` concept's keys are documented in
  `ExTTRPGDev.RuleSystem.Loader`.

  ## filter.field_includes

  `"field_includes"` *(`%{"field" => string, "value" => string}`, optional,
  under `"filter"`)* — restricts a selection progression's options to
  concepts whose `field` metadata list includes `value`. Where
  `filter.active_in` offers whatever any of the character's active concepts
  lists, this names one entry, so a progression can be one class's own:

  ```toml
  [character_progression.wizard_spells.filter]
  field_includes = { field = "classes", value = "wizard" }
  ```

  A concept without `field`, or whose `field` isn't a list, is never an
  option. `value` is compared as written: it needn't name a concept.

  The load fails with `{:invalid_progression, message}` when the value
  isn't a table of exactly a string `field` and a string `value`, or when
  the progression's `filter` isn't a table.

  ## source

  `"source"` *(string `"type_id.concept_id"`, optional)* — the concept a
  selection progression picks for: a class's own spell progression names
  the class (`source = "class.wizard"`), so a spell learned through it is
  that class's, and uses that class's spellcasting ability, even if it's
  on another class's list too.

  An inventory item a progression adds (`add_on_progression`) records it
  as its `source` (see `ExTTRPGDev.Characters.InventoryItem`). Decisions
  record nothing: a progression decision's scope names its progression,
  which names its source.

  The load fails with `{:invalid_progression, message}` when the value
  isn't a `"type_id.concept_id"` string naming a defined concept.
  """

  alias ExTTRPGDev.RuleSystem.Vocabulary

  @progression_type Vocabulary.progression_type()
  @field_includes_key "field_includes"
  @source_key Vocabulary.progression_source_key()

  @doc """
  Checks every progression's `filter` (a table) with its `field_includes`,
  and its `source`. Returns
  `:ok` or `{:error, {:invalid_progression, message}}`.
  """
  @spec validate(map()) :: :ok | {:error, {:invalid_progression, String.t()}}
  def validate(concept_metadata) do
    concept_metadata
    |> Enum.filter(fn {{type, _id}, _meta} -> type == @progression_type end)
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {{_type, id}, meta} ->
      check_filter(id, meta["filter"]) ||
        check_source(id, meta[@source_key], concept_metadata)
    end)
  end

  # A filter that isn't a table can't be read for field_includes (and
  # would crash computing the progression's options).
  defp check_filter(_id, nil), do: nil

  defp check_filter(id, filter) when is_map(filter),
    do: check_field_includes(id, filter[@field_includes_key])

  defp check_filter(id, other),
    do: error("#{@progression_type}.#{id}.filter must be a table, got: #{inspect(other)}")

  defp check_field_includes(_id, nil), do: nil

  defp check_field_includes(_id, %{"field" => field, "value" => value} = table)
       when is_binary(field) and is_binary(value) and map_size(table) == 2,
       do: nil

  defp check_field_includes(id, other) do
    error(
      "#{@progression_type}.#{id}.filter.#{@field_includes_key} must be a table of a " <>
        "string field and a string value, got: #{inspect(other)}"
    )
  end

  defp check_source(_id, nil, _concept_metadata), do: nil

  defp check_source(id, value, concept_metadata) do
    case parse_source(value) do
      {:ok, key} when is_map_key(concept_metadata, key) ->
        nil

      {:ok, {type, concept_id}} ->
        error(
          "#{@progression_type}.#{id}.#{@source_key} names #{type}('#{concept_id}'), " <>
            "which isn't defined"
        )

      :error ->
        error(
          "#{@progression_type}.#{id}.#{@source_key} must be a \"type_id.concept_id\" " <>
            "string, got: #{inspect(value)}"
        )
    end
  end

  defp parse_source(value) when is_binary(value) do
    case String.split(value, ".", parts: 2) do
      [type, id] when type != "" and id != "" -> {:ok, {type, id}}
      _ -> :error
    end
  end

  defp parse_source(_value), do: :error

  defp error(message), do: {:error, {:invalid_progression, message}}

  @doc """
  The `{type_id, concept_id}` a progression's metadata names as its
  `source`, or `nil` when it names none.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.ProgressionRules.source(%{"source" => "class.wizard"})
      {"class", "wizard"}
      iex> ExTTRPGDev.RuleSystem.ProgressionRules.source(%{"type" => "spell"})
      nil

  """
  @spec source(map()) :: {String.t(), String.t()} | nil
  def source(meta) do
    case parse_source(meta[@source_key]) do
      {:ok, key} -> key
      :error -> nil
    end
  end

  @doc """
  Whether a concept with metadata `meta` passes a progression filter's
  `field_includes` (`nil` when the filter has none, which every concept
  passes).

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.ProgressionRules
      iex> ProgressionRules.field_includes?(%{"classes" => ["wizard"]}, %{"field" => "classes", "value" => "wizard"})
      true
      iex> ProgressionRules.field_includes?(%{"classes" => ["cleric"]}, %{"field" => "classes", "value" => "wizard"})
      false
      iex> ProgressionRules.field_includes?(%{}, %{"field" => "classes", "value" => "wizard"})
      false
      iex> ProgressionRules.field_includes?(%{}, nil)
      true

  """
  @spec field_includes?(map(), map() | nil) :: boolean()
  def field_includes?(_meta, nil), do: true

  def field_includes?(meta, %{"field" => field, "value" => value}) do
    case meta[field] do
      list when is_list(list) -> value in list
      _ -> false
    end
  end
end
