defmodule ExTTRPGDev.Characters.AppliedConcept do
  @moduledoc """
  A concept applied to a character (a condition such as poisoned, a state
  such as raging): see `ExTTRPGDev.Characters.apply_concept/5`.

  - `:type` — the concept type ID, one of the system's
    `appliable_concept_types`.
  - `:id` — the concept ID.
  - `:level` — the applied level, within `1..levels` for a concept with
    `levels`, and `1` for one without.
  - `:durations` — how long it lasts: one `ExTTRPGDev.Characters.Duration`
    per application still running, in the order they were applied. The
    concept is removed when the last one ends. `nil` when not recorded (an
    entry saved before durations existed), which stands for the one
    duration the concept's `ends_on` and `lasts` give.

  - `:unknown_fields` — the saved entry's JSON keys this version of the
    library doesn't know, kept so they're written back on save (see
    `ExTTRPGDev.Characters.UnknownFields`).

  Saved as a JSON object, so an entry can gain fields without changing
  the shape of the ones already saved.
  """

  alias ExTTRPGDev.Characters.{Duration, UnknownFields}

  @type t :: %__MODULE__{
          type: String.t(),
          id: String.t(),
          level: pos_integer(),
          durations: [Duration.t()] | nil,
          unknown_fields: UnknownFields.t()
        }

  @enforce_keys [:type, :id]
  defstruct [:type, :id, level: 1, durations: nil, unknown_fields: %{}]

  @json_keys ~w(type id level durations)

  @doc "The `{type, id}` key of the applied concept."
  @spec key(t()) :: {String.t(), String.t()}
  def key(%__MODULE__{type: type, id: id}), do: {type, id}

  @doc "Encodes an applied concept for character JSON."
  @spec to_json_map(t()) :: map()
  def to_json_map(%__MODULE__{} = applied) do
    %{"type" => applied.type, "id" => applied.id, "level" => applied.level}
    |> put_durations(applied.durations)
    |> UnknownFields.put(applied.unknown_fields, @json_keys)
  end

  defp put_durations(map, nil), do: map

  defp put_durations(map, durations),
    do: Map.put(map, "durations", Enum.map(durations, &Duration.to_json_map/1))

  @doc """
  Decodes an applied concept from its character-JSON map form. An entry
  without `"level"` is at level 1, and one without `"durations"` has them
  unrecorded (`nil`).

  Raises `ArgumentError` on a malformed entry (a hand-edited file): a
  missing type or ID, a level that isn't a positive integer, or malformed
  durations.
  """
  @spec from_json_map!(map()) :: t()
  def from_json_map!(%{"type" => type, "id" => id} = map)
      when is_binary(type) and is_binary(id) do
    case Map.get(map, "level", 1) do
      level when is_integer(level) and level >= 1 ->
        %__MODULE__{
          type: type,
          id: id,
          level: level,
          durations: parse_durations(map["durations"]),
          unknown_fields: UnknownFields.take(map, @json_keys)
        }

      other ->
        raise ArgumentError,
              "applied concept #{type}('#{id}') level must be a positive integer, " <>
                "got: #{inspect(other)}"
    end
  end

  def from_json_map!(other) do
    raise ArgumentError,
          "applied concept entries need a string type and id, got: #{inspect(other)}"
  end

  defp parse_durations(nil), do: nil

  defp parse_durations(durations) when is_list(durations),
    do: Enum.map(durations, &Duration.from_json_map!/1)

  defp parse_durations(other),
    do: raise(ArgumentError, "applied concept durations must be a list, got: #{inspect(other)}")
end
