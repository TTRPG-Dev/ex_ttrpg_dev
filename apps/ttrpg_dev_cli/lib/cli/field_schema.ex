defmodule ExTTRPGDev.CLI.FieldSchema do
  @moduledoc """
  Renders a concept type's schema (its `ExTTRPGDev.RuleSystem.Field`s,
  see `ExTTRPGDev.RuleSystem.FieldRules`) for the JSON protocol: what a
  form for a new concept of the type asks for.

  Each field is a map with `type` (the schema's type name, such as
  `"enum"`) and `required`, plus only the keys its type uses and the
  schema sets: `label`, `min`, `max`, `values`, `concept_type`, `of` (a
  list's element, a field) and `fields` (a table's keys, by name). An
  unset key is left out, not sent as null, so a form reads a key's
  presence as "this applies".
  """

  alias ExTTRPGDev.RuleSystem.Field

  @optional_keys [:label, :min, :max, :values, :concept_type]

  @doc """
  The fields of a schema, by name.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.Field
      iex> ExTTRPGDev.CLI.FieldSchema.serialize(%{
      ...>   "weight" => %Field{type: :number, min: 0},
      ...>   "tags" => %Field{type: :list, of: %Field{type: :string}}
      ...> })
      %{
        "weight" => %{type: "number", required: false, min: 0},
        "tags" => %{type: "list", required: false, of: %{type: "string", required: false}}
      }

  """
  @spec serialize(%{String.t() => Field.t()}) :: %{String.t() => map()}
  def serialize(fields), do: Map.new(fields, fn {name, field} -> {name, field(field)} end)

  defp field(%Field{} = field) do
    %{type: Atom.to_string(field.type), required: field.required}
    |> Map.merge(field |> Map.take(@optional_keys) |> Map.reject(fn {_, v} -> is_nil(v) end))
    |> put_nested(:of, field.of && field(field.of))
    |> put_nested(:fields, field.fields && serialize(field.fields))
  end

  defp put_nested(map, _key, nil), do: map
  defp put_nested(map, key, value), do: Map.put(map, key, value)
end
