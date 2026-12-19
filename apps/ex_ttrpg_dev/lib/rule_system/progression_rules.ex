defmodule ExTTRPGDev.RuleSystem.ProgressionRules do
  @moduledoc """
  Reads and validates the selection-progression keys below. The rest of a
  `character_progression` concept's keys are documented in
  `ExTTRPGDev.RuleSystem.Loader`.

  ## filter

  A progression's `"filter"` must be a table: the load fails with
  `{:invalid_progression, message}` otherwise. Its `"field_includes"` is
  documented in `ExTTRPGDev.RuleSystem.OptionFilter`; a malformed one fails
  the load the same way. Its other keys are documented in
  `ExTTRPGDev.RuleSystem.Loader`.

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

  alias ExTTRPGDev.RuleSystem.OptionFilter
  alias ExTTRPGDev.RuleSystem.Vocabulary

  @progression_type Vocabulary.progression_type()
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

  defp check_filter(id, filter) when is_map(filter) do
    case OptionFilter.check_field_includes(
           "#{@progression_type}.#{id}.filter",
           filter["field_includes"]
         ) do
      nil -> nil
      message -> error(message)
    end
  end

  defp check_filter(id, other),
    do: error("#{@progression_type}.#{id}.filter must be a table, got: #{inspect(other)}")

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
end
