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
  isn't a table of exactly a string `field` and a string `value`.
  """

  alias ExTTRPGDev.RuleSystem.Vocabulary

  @progression_type Vocabulary.progression_type()
  @field_includes_key "field_includes"

  @doc """
  Checks every progression's `filter.field_includes`. Returns `:ok` or
  `{:error, {:invalid_progression, message}}`.
  """
  @spec validate(map()) :: :ok | {:error, {:invalid_progression, String.t()}}
  def validate(concept_metadata) do
    concept_metadata
    |> Enum.filter(fn {{type, _id}, _meta} -> type == @progression_type end)
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {{_type, id}, meta} -> check_progression(id, meta) end)
  end

  defp check_progression(id, %{"filter" => %{@field_includes_key => value}}),
    do: check_field_includes(id, value)

  defp check_progression(_id, _meta), do: nil

  defp check_field_includes(_id, %{"field" => field, "value" => value} = table)
       when is_binary(field) and is_binary(value) and map_size(table) == 2,
       do: nil

  defp check_field_includes(id, other) do
    error(
      "#{@progression_type}.#{id}.filter.#{@field_includes_key} must be a table of a " <>
        "string field and a string value, got: #{inspect(other)}"
    )
  end

  defp error(message), do: {:error, {:invalid_progression, message}}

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
