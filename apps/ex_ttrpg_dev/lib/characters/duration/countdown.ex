defmodule ExTTRPGDev.Characters.Duration.Countdown do
  @moduledoc """
  An event a duration counts down (see `ExTTRPGDev.Characters.Duration`):
  each time the caller triggers `:event`, `:remaining` drops by one, and
  the duration ends when it reaches 0.

  - `:event` — the event ID.
  - `:remaining` — occurrences left, a positive integer.
  - `:unknown_fields` — the saved countdown's JSON keys this version of
    the library doesn't know (see `ExTTRPGDev.Characters.UnknownFields`).
  """

  alias ExTTRPGDev.Characters.UnknownFields

  @type t :: %__MODULE__{
          event: String.t(),
          remaining: pos_integer(),
          unknown_fields: UnknownFields.t()
        }

  @enforce_keys [:event, :remaining]
  defstruct [:event, :remaining, unknown_fields: %{}]

  @json_keys ~w(event remaining)

  @doc "Encodes a countdown for character JSON."
  @spec to_json_map(t()) :: map()
  def to_json_map(%__MODULE__{} = countdown) do
    %{"event" => countdown.event, "remaining" => countdown.remaining}
    |> UnknownFields.put(countdown.unknown_fields, @json_keys)
  end

  @doc """
  Decodes a countdown from its character-JSON map form.

  Raises `ArgumentError` on a malformed countdown (a hand-edited file): a
  missing event, or a remaining count that isn't a positive integer.
  """
  @spec from_json_map!(map()) :: t()
  def from_json_map!(%{"event" => event, "remaining" => remaining} = map)
      when is_binary(event) and is_integer(remaining) do
    if remaining < 1, do: raise_malformed(map)

    %__MODULE__{
      event: event,
      remaining: remaining,
      unknown_fields: UnknownFields.take(map, @json_keys)
    }
  end

  def from_json_map!(other), do: raise_malformed(other)

  defp raise_malformed(other) do
    raise ArgumentError,
          "a duration's ends_on entries need a string event and a positive integer " <>
            "remaining, got: #{inspect(other)}"
  end
end
