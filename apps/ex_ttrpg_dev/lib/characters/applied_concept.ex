defmodule ExTTRPGDev.Characters.AppliedConcept do
  @moduledoc """
  A concept applied to a character (a condition such as poisoned, a state
  such as raging): see `ExTTRPGDev.Characters.apply_concept/5`.

  - `:type` — the concept type ID, one of the system's
    `appliable_concept_types`.
  - `:id` — the concept ID.
  - `:level` — the applied level, within `1..levels` for a concept with
    `levels`, and `1` for one without.

  Saved as a JSON object, so an entry can gain fields without changing
  the shape of the ones already saved.
  """

  @type t :: %__MODULE__{type: String.t(), id: String.t(), level: pos_integer()}

  @enforce_keys [:type, :id]
  defstruct [:type, :id, level: 1]

  @doc "The `{type, id}` key of the applied concept."
  @spec key(t()) :: {String.t(), String.t()}
  def key(%__MODULE__{type: type, id: id}), do: {type, id}

  @doc "Encodes an applied concept for character JSON."
  @spec to_json_map(t()) :: map()
  def to_json_map(%__MODULE__{} = applied),
    do: %{"type" => applied.type, "id" => applied.id, "level" => applied.level}

  @doc """
  Decodes an applied concept from its character-JSON map form. An entry
  without `"level"` is at level 1.

  Raises `ArgumentError` on a malformed entry (a hand-edited file): a
  missing type or ID, or a level that isn't a positive integer.
  """
  @spec from_json_map!(map()) :: t()
  def from_json_map!(%{"type" => type, "id" => id} = map)
      when is_binary(type) and is_binary(id) do
    case Map.get(map, "level", 1) do
      level when is_integer(level) and level >= 1 ->
        %__MODULE__{type: type, id: id, level: level}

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
end
