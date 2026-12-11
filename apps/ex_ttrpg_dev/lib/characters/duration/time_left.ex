defmodule ExTTRPGDev.Characters.Duration.TimeLeft do
  @moduledoc """
  The time a duration has left (see `ExTTRPGDev.Characters.Duration`):
  it drops as the caller passes time
  (`ExTTRPGDev.Characters.pass_time/4`), and the duration ends when it
  reaches 0.

  - `:remaining` — how much is left, a positive integer count of `:unit`.
  - `:unit` — the time unit `:remaining` counts: the system's base unit
    when it was recorded. Kept so a saved count still means the same
    amount of time if the system's base unit changes later.
  - `:unknown_fields` — the saved entry's JSON keys this version of the
    library doesn't know (see `ExTTRPGDev.Characters.UnknownFields`).
  """

  alias ExTTRPGDev.Characters.UnknownFields

  @type t :: %__MODULE__{
          remaining: pos_integer(),
          unit: String.t(),
          unknown_fields: UnknownFields.t()
        }

  @enforce_keys [:remaining, :unit]
  defstruct [:remaining, :unit, unknown_fields: %{}]

  @json_keys ~w(remaining unit)

  @doc "Encodes time left for character JSON."
  @spec to_json_map(t()) :: map()
  def to_json_map(%__MODULE__{} = time_left) do
    %{"remaining" => time_left.remaining, "unit" => time_left.unit}
    |> UnknownFields.put(time_left.unknown_fields, @json_keys)
  end

  @doc """
  Decodes time left from its character-JSON map form.

  Raises `ArgumentError` on a malformed entry (a hand-edited file): a
  missing unit, or a remaining count that isn't a positive integer.
  """
  @spec from_json_map!(map()) :: t()
  def from_json_map!(%{"remaining" => remaining, "unit" => unit} = map)
      when is_integer(remaining) and is_binary(unit) do
    if remaining < 1, do: raise_malformed(map)

    %__MODULE__{
      remaining: remaining,
      unit: unit,
      unknown_fields: UnknownFields.take(map, @json_keys)
    }
  end

  def from_json_map!(other), do: raise_malformed(other)

  defp raise_malformed(other) do
    raise ArgumentError,
          "a duration's time_left needs a positive integer remaining and a string unit, " <>
            "got: #{inspect(other)}"
  end
end
