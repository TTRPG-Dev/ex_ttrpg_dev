defmodule ExTTRPGDev.Characters.Duration do
  @moduledoc """
  How long one application of an applied concept lasts: see
  `ExTTRPGDev.Characters.AppliedConcept`.

  Each time a concept is applied it gains a duration of its own, as the
  SRD's conditions do ("each instance of the condition has its own
  duration"). The concept stays applied until every one of its durations
  has ended.

  - `:ends_on` — the events this duration counts down
    (`ExTTRPGDev.Characters.Duration.Countdown`). It ends when any of them
    reaches 0. With none, it never ends, and the concept stays applied
    until it's removed.
  - `:unknown_fields` — the saved duration's JSON keys this version of the
    library doesn't know (see `ExTTRPGDev.Characters.UnknownFields`).

  Saved as a JSON object, so a duration can gain kinds of countdown (time,
  #260) without changing the shape of the ones already saved.
  """

  alias ExTTRPGDev.Characters.Duration.Countdown
  alias ExTTRPGDev.Characters.UnknownFields
  alias ExTTRPGDev.RuleSystem.AppliedRules

  @type t :: %__MODULE__{
          ends_on: [Countdown.t()],
          unknown_fields: UnknownFields.t()
        }

  defstruct ends_on: [], unknown_fields: %{}

  @json_keys ~w(ends_on)

  @doc """
  A fresh duration from a parsed `ends_on` (see
  `ExTTRPGDev.RuleSystem.AppliedRules.parse_ends_on/2`).

  ## Examples

      iex> ExTTRPGDev.Characters.Duration.new([{"turn_end", 10}])
      %ExTTRPGDev.Characters.Duration{
        ends_on: [%ExTTRPGDev.Characters.Duration.Countdown{event: "turn_end", remaining: 10}]
      }

  """
  @spec new(AppliedRules.ends_on()) :: t()
  def new(ends_on) do
    %__MODULE__{
      ends_on: for({event, n} <- ends_on, do: %Countdown{event: event, remaining: n})
    }
  end

  @doc """
  Whether the duration never ends: it counts down nothing, and carries no
  saved fields this version doesn't know (which might count something
  down in a newer one).
  """
  @spec indefinite?(t()) :: boolean()
  def indefinite?(%__MODULE__{ends_on: [], unknown_fields: unknown}), do: unknown == %{}
  def indefinite?(%__MODULE__{}), do: false

  @doc "Encodes a duration for character JSON."
  @spec to_json_map(t()) :: map()
  def to_json_map(%__MODULE__{} = duration) do
    %{"ends_on" => Enum.map(duration.ends_on, &Countdown.to_json_map/1)}
    |> UnknownFields.put(duration.unknown_fields, @json_keys)
  end

  @doc """
  Decodes a duration from its character-JSON map form. A duration without
  `"ends_on"` counts nothing down.

  Raises `ArgumentError` on a malformed duration (a hand-edited file).
  """
  @spec from_json_map!(map()) :: t()
  def from_json_map!(map) when is_map(map) do
    case Map.get(map, "ends_on", []) do
      countdowns when is_list(countdowns) ->
        %__MODULE__{
          ends_on: Enum.map(countdowns, &Countdown.from_json_map!/1),
          unknown_fields: UnknownFields.take(map, @json_keys)
        }

      other ->
        raise ArgumentError, "a duration's ends_on must be a list, got: #{inspect(other)}"
    end
  end

  def from_json_map!(other),
    do: raise(ArgumentError, "a duration must be an object, got: #{inspect(other)}")
end
