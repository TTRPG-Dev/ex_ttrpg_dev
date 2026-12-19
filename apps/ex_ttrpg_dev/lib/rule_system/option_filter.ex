defmodule ExTTRPGDev.RuleSystem.OptionFilter do
  @moduledoc """
  The option filter keys that read only a candidate concept's own
  metadata, shared by the routes that offer options from a concept type.

  ## field_includes

  `"field_includes"` *(`%{"field" => string, "value" => string}`, optional,
  under `"filter"`)* — restricts the options to concepts whose `field`
  metadata list includes `value`. Where a progression's `filter.active_in`
  offers whatever any of the character's active concepts lists, this
  names one entry, so a progression can be one class's own:

  ```toml
  [character_progression.wizard_spells.filter]
  field_includes = { field = "classes", value = "wizard" }
  ```

  A concept without `field`, or whose `field` isn't a list, is never an
  option. `value` is compared as written: it needn't name a concept. A
  value that isn't a table of exactly a string `field` and a string
  `value` fails the load (see `check_field_includes/2`).
  """

  @field_includes_key "field_includes"

  @doc """
  The problem with a filter's `field_includes` value, as a message naming
  `path` (where the filter is, for the message), or `nil` when it's
  absent or well formed.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.OptionFilter
      iex> OptionFilter.check_field_includes("x.filter", %{"field" => "classes", "value" => "wizard"})
      nil
      iex> OptionFilter.check_field_includes("x.filter", "wizard")
      ~s|x.filter.field_includes must be a table of a string field and a string value, got: "wizard"|

  """
  @spec check_field_includes(String.t(), term()) :: String.t() | nil
  def check_field_includes(_path, nil), do: nil

  def check_field_includes(_path, %{"field" => field, "value" => value} = table)
      when is_binary(field) and is_binary(value) and map_size(table) == 2,
      do: nil

  def check_field_includes(path, other) do
    "#{path}.#{@field_includes_key} must be a table of a string field and a string value, " <>
      "got: #{inspect(other)}"
  end

  @doc """
  Whether a concept with metadata `meta` passes a filter's
  `field_includes` (`nil` when the filter has none, which every concept
  passes).

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.OptionFilter
      iex> OptionFilter.field_includes?(%{"classes" => ["wizard"]}, %{"field" => "classes", "value" => "wizard"})
      true
      iex> OptionFilter.field_includes?(%{"classes" => ["cleric"]}, %{"field" => "classes", "value" => "wizard"})
      false
      iex> OptionFilter.field_includes?(%{}, %{"field" => "classes", "value" => "wizard"})
      false
      iex> OptionFilter.field_includes?(%{}, nil)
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
