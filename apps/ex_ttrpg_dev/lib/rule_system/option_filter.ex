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

  ## On choices

  A concept's choice may have a `"filter"` too, narrowing the concepts it
  offers (its `options`, or every concept of its `type` without them) to
  those that pass, as a High Elf chooses any wizard cantrip:

  ```toml
  [race.high_elf.choices.cantrip]
  type = "spell"
  grants_to = "inventory"
  filter = { level = 0, field_includes = { field = "classes", value = "wizard" } }
  ```

  A choice's filter takes only the keys that read the candidate's own
  metadata:

  - `"level"` *(integer)* — the candidate's level is exactly this: the
    value of its type's `level_field` (see "Level fields" in
    `ExTTRPGDev.RuleSystem.RuleModule`), `0` when absent;
  - `"field_includes"` — as above.

  A progression's other filter keys read the character (`max_level_node`,
  `active_in`), so a choice refuses them. The load fails with
  `{:invalid_choice_filter, message}` when a choice's filter isn't a
  table, names another key, or has a malformed value (see
  `check_choice_filter/2`). Pending options, answering the choice and the
  load's checks over what a choice can select all apply the filter (see
  `filter_ids/4`).
  """

  @field_includes_key "field_includes"
  @level_key "level"
  @choice_keys [@level_key, @field_includes_key]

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

  @doc """
  The problem with a choice's `filter`, as a message naming `path` (where
  the filter is), or `nil` when it's absent or well formed.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.OptionFilter
      iex> OptionFilter.check_choice_filter("c.filter", %{"level" => 0})
      nil
      iex> OptionFilter.check_choice_filter("c.filter", %{"min_level" => 1})
      "c.filter may only have level and field_includes, got: min_level"

  """
  @spec check_choice_filter(String.t(), term()) :: String.t() | nil
  def check_choice_filter(_path, nil), do: nil

  def check_choice_filter(path, filter) when is_map(filter) do
    case Map.keys(filter) -- @choice_keys do
      [] ->
        check_level(path, filter[@level_key]) ||
          check_field_includes(path, filter[@field_includes_key])

      others ->
        "#{path} may only have level and field_includes, got: " <>
          (others |> Enum.sort() |> Enum.join(", "))
    end
  end

  def check_choice_filter(path, other), do: "#{path} must be a table, got: #{inspect(other)}"

  defp check_level(_path, nil), do: nil
  defp check_level(_path, level) when is_integer(level), do: nil
  defp check_level(path, other), do: "#{path}.level must be an integer, got: #{inspect(other)}"

  @doc """
  Whether a concept with metadata `meta` passes a choice's `filter` (`nil`
  passes everything). `level_field` is the field of its type holding its
  level (the type's `level_field`).

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.OptionFilter
      iex> filter = %{"level" => 0, "field_includes" => %{"field" => "classes", "value" => "wizard"}}
      iex> OptionFilter.matches?(%{"spell_level" => 0, "classes" => ["wizard"]}, filter, "spell_level")
      true
      iex> OptionFilter.matches?(%{"spell_level" => 1, "classes" => ["wizard"]}, filter, "spell_level")
      false
      iex> OptionFilter.matches?(%{"classes" => ["wizard"]}, filter, "spell_level")
      true

  """
  @spec matches?(map(), map() | nil, String.t() | nil) :: boolean()
  def matches?(_meta, nil, _level_field), do: true

  def matches?(meta, filter, level_field) do
    level_matches?(meta, filter[@level_key], level_field) and
      field_includes?(meta, filter[@field_includes_key])
  end

  defp level_matches?(_meta, nil, _level_field), do: true

  defp level_matches?(meta, level, level_field),
    do: level_of(meta, level_field) == level

  @doc """
  The level of a concept with metadata `meta`, whose type holds it in
  `level_field`: `0` when absent, or when the type names no level field
  (which a level filter refuses at load, see `ExTTRPGDev.RuleSystem.FieldRules`).

  ## Examples

      iex> ExTTRPGDev.RuleSystem.OptionFilter.level_of(%{"spell_level" => 3}, "spell_level")
      3
      iex> ExTTRPGDev.RuleSystem.OptionFilter.level_of(%{}, "spell_level")
      0

  """
  @spec level_of(map(), String.t() | nil) :: term()
  def level_of(_meta, nil), do: 0
  def level_of(meta, level_field), do: Map.get(meta, level_field, 0)

  @doc """
  Of concept ids `ids` of the type offered, those passing `filter`, in
  order. `offered` is the type and its level field, `{type,
  level_field}`. An id with no metadata is kept only when there's no
  filter.
  """
  @spec filter_ids([term()], {String.t(), String.t() | nil}, map(), map() | nil) :: [term()]
  def filter_ids(ids, _offered, _concept_metadata, nil), do: ids

  def filter_ids(ids, {type, level_field}, concept_metadata, filter) do
    Enum.filter(ids, fn id ->
      case Map.fetch(concept_metadata, {type, id}) do
        {:ok, meta} -> matches?(meta, filter, level_field)
        :error -> false
      end
    end)
  end
end
