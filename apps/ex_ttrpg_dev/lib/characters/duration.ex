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
    reaches 0.
  - `:time_left` — the time it has left
    (`ExTTRPGDev.Characters.Duration.TimeLeft`), or `nil` when it isn't
    limited in time. It ends when that reaches 0.

  A duration ends on whichever comes first. With neither, it never ends,
  and the concept stays applied until it's removed.
  - `:unknown_fields` — the saved duration's JSON keys this version of the
    library doesn't know (see `ExTTRPGDev.Characters.UnknownFields`).

  Saved as a JSON object, so a duration can gain kinds of countdown
  without changing the shape of the ones already saved.
  """

  alias ExTTRPGDev.Characters.Duration.{Countdown, TimeLeft}
  alias ExTTRPGDev.Characters.UnknownFields
  alias ExTTRPGDev.RuleSystem.AppliedRules

  @type t :: %__MODULE__{
          ends_on: [Countdown.t()],
          time_left: TimeLeft.t() | nil,
          unknown_fields: UnknownFields.t()
        }

  defstruct ends_on: [], time_left: nil, unknown_fields: %{}

  @json_keys ~w(ends_on time_left)

  @doc """
  A fresh duration from a parsed `ends_on` (see
  `ExTTRPGDev.RuleSystem.AppliedRules.parse_ends_on/2`) and, when it's
  limited in time, `{remaining, unit}` (`nil` when it isn't).

  ## Examples

      iex> ExTTRPGDev.Characters.Duration.new([{"turn_end", 10}])
      %ExTTRPGDev.Characters.Duration{
        ends_on: [%ExTTRPGDev.Characters.Duration.Countdown{event: "turn_end", remaining: 10}]
      }

  """
  @spec new(AppliedRules.ends_on(), {pos_integer(), String.t()} | nil) :: t()
  def new(ends_on, time_left \\ nil) do
    %__MODULE__{
      ends_on: for({event, n} <- ends_on, do: %Countdown{event: event, remaining: n}),
      time_left: new_time_left(time_left)
    }
  end

  defp new_time_left(nil), do: nil
  defp new_time_left({remaining, unit}), do: %TimeLeft{remaining: remaining, unit: unit}

  @doc """
  Whether the duration never ends: it counts down nothing, has no time
  limit, and carries no saved fields this version doesn't know (which
  might count something down in a newer one).
  """
  @spec indefinite?(t()) :: boolean()
  def indefinite?(%__MODULE__{ends_on: [], time_left: nil, unknown_fields: unknown}),
    do: unknown == %{}

  def indefinite?(%__MODULE__{}), do: false

  @doc """
  Counts one occurrence of `event_id` against the duration: every
  countdown of that event drops by one. Returns `{:running, duration}`, or
  `:ended` when a countdown reached 0.

  ## Examples

      iex> alias ExTTRPGDev.Characters.Duration
      iex> Duration.count(Duration.new([{"turn_end", 2}]), "turn_end")
      {:running, Duration.new([{"turn_end", 1}])}
      iex> Duration.count(Duration.new([{"turn_end", 2}, {"long_rest", 1}]), "long_rest")
      :ended

  """
  @spec count(t(), String.t()) :: {:running, t()} | :ended
  def count(%__MODULE__{ends_on: countdowns} = duration, event_id) do
    counted =
      for %Countdown{event: event} = countdown <- countdowns do
        if event == event_id,
          do: %{countdown | remaining: countdown.remaining - 1},
          else: countdown
      end

    if Enum.any?(counted, &(&1.remaining < 1)),
      do: :ended,
      else: {:running, %{duration | ends_on: counted}}
  end

  @doc """
  Passes `amount` base units of time (a non-negative integer) against the
  duration's time left, given the system's units (see
  `ExTTRPGDev.RuleSystem.TimeRules.units/1`) and base unit. Returns
  `{:running, duration}`, with what's left counted in the base unit, or
  `:ended` when no time is left. Event countdowns aren't touched.

  A duration not limited in time, or limited in a unit the system no
  longer declares, can't count down and keeps running unchanged.

  ## Examples

      iex> alias ExTTRPGDev.Characters.Duration
      iex> units = %{"second" => 1, "minute" => 60}
      iex> Duration.pass(Duration.new([], {2, "minute"}), 30, units, "second")
      {:running, Duration.new([], {90, "second"})}
      iex> Duration.pass(Duration.new([], {60, "second"}), 60, units, "second")
      :ended

  """
  @spec pass(t(), non_neg_integer(), %{String.t() => pos_integer()}, String.t()) ::
          {:running, t()} | :ended
  def pass(%__MODULE__{time_left: nil} = duration, _amount, _units, _base_unit),
    do: {:running, duration}

  def pass(%__MODULE__{time_left: time_left} = duration, amount, units, base_unit) do
    case Map.fetch(units, time_left.unit) do
      :error -> {:running, duration}
      {:ok, _factor} when amount == 0 -> {:running, duration}
      {:ok, factor} -> pass_known(duration, time_left.remaining * factor - amount, base_unit)
    end
  end

  defp pass_known(_duration, left, _base_unit) when left < 1, do: :ended

  defp pass_known(%__MODULE__{time_left: time_left} = duration, left, base_unit),
    do: {:running, %{duration | time_left: %{time_left | remaining: left, unit: base_unit}}}

  @doc """
  The duration with its time left counted in the base unit, given the
  system's units (see `ExTTRPGDev.RuleSystem.TimeRules.units/1`) and base
  unit, so two durations can be compared whatever unit each was saved
  in. Time left in a unit the system no longer declares is left as it is.

  ## Examples

      iex> alias ExTTRPGDev.Characters.Duration
      iex> units = %{"second" => 1, "minute" => 60}
      iex> Duration.in_base_units(Duration.new([], {2, "minute"}), units, "second")
      Duration.new([], {120, "second"})

  """
  @spec in_base_units(t(), %{String.t() => pos_integer()}, String.t() | nil) :: t()
  def in_base_units(%__MODULE__{time_left: nil} = duration, _units, _base_unit), do: duration

  def in_base_units(%__MODULE__{time_left: time_left} = duration, units, base_unit) do
    case Map.fetch(units, time_left.unit) do
      {:ok, factor} ->
        converted = %{time_left | remaining: time_left.remaining * factor, unit: base_unit}
        %{duration | time_left: converted}

      :error ->
        duration
    end
  end

  @doc "Whether the duration counts down `event_id`."
  @spec counts?(t(), String.t()) :: boolean()
  def counts?(%__MODULE__{ends_on: countdowns}, event_id),
    do: Enum.any?(countdowns, &(&1.event == event_id))

  @doc "Encodes a duration for character JSON."
  @spec to_json_map(t()) :: map()
  def to_json_map(%__MODULE__{} = duration) do
    %{"ends_on" => Enum.map(duration.ends_on, &Countdown.to_json_map/1)}
    |> put_time_left(duration.time_left)
    |> UnknownFields.put(duration.unknown_fields, @json_keys)
  end

  @doc """
  Decodes a duration from its character-JSON map form. A duration without
  `"ends_on"` counts no events down, and one without `"time_left"` isn't
  limited in time.

  Raises `ArgumentError` on a malformed duration (a hand-edited file).
  """
  @spec from_json_map!(map()) :: t()
  def from_json_map!(map) when is_map(map) do
    case Map.get(map, "ends_on", []) do
      countdowns when is_list(countdowns) ->
        %__MODULE__{
          ends_on: Enum.map(countdowns, &Countdown.from_json_map!/1),
          time_left: parse_time_left(map["time_left"]),
          unknown_fields: UnknownFields.take(map, @json_keys)
        }

      other ->
        raise ArgumentError, "a duration's ends_on must be a list, got: #{inspect(other)}"
    end
  end

  def from_json_map!(other),
    do: raise(ArgumentError, "a duration must be an object, got: #{inspect(other)}")

  defp put_time_left(map, nil), do: map

  defp put_time_left(map, time_left),
    do: Map.put(map, "time_left", TimeLeft.to_json_map(time_left))

  defp parse_time_left(nil), do: nil
  defp parse_time_left(map), do: TimeLeft.from_json_map!(map)
end
