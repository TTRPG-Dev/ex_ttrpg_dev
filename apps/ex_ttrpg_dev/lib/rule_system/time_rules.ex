defmodule ExTTRPGDev.RuleSystem.TimeRules do
  @moduledoc """
  Reads and validates a system's time units (see "Time units" below):
  amounts of time that convert by ratio, such as a 6-second round, a
  60-second minute. Passing time is `ExTTRPGDev.Characters.pass_time/4`.

  One unit is the base unit (it has no `equals`), and every other unit is a
  whole multiple of another unit, so every unit is a whole number of base
  units. Durations are counted in base units.

  `validate/1` runs when the graph is built. The readers assume validated
  metadata.

  ## Time units

  Concepts of the reserved `"time_unit"` type are amounts of time that
  convert by ratio: a 6-second round, a 60-second minute, a 10-minute
  turn in a system that has one. Which units exist, and their ratios,
  are the system's. A system without them (Blades in the Dark, PbtA) loads
  unchanged. Keys:

  - `"equals"` *(`{amount = n, unit = id}`, optional)* — how many of
    another unit this one is, a positive integer: `[time_unit.minute]`
    with `equals = {amount = 60, unit = "second"}`.

  Exactly one unit has no `equals`: the base unit, which durations are
  counted in. Every other unit is a whole multiple of another, so every
  unit is a whole number of base units, with no fractions. Time units
  are separate from events (`"event"` concepts, see
  `ExTTRPGDev.RuleSystem.ResourceRules`): an event marks a moment
  the caller announces (dawn, the end of a turn), and has no length.

  A time unit is never active, so it may not declare `contributes`. A
  malformed `equals`, one naming an undeclared unit, a chain of `equals`
  that loops, or a count of base units other than one fails the load with
  `{:invalid_time_unit, message}`. `"equals"` on a concept of another type
  logs a warning, unless the system lists it in `custom_metadata_keys`.
  """

  alias ExTTRPGDev.RuleSystem.Vocabulary

  @time_unit_type Vocabulary.time_unit_type()

  @doc """
  Every time unit the system declares, with how many base units it is.
  Empty for a system without time units. A unit that doesn't convert
  (its `equals` loops or names an undeclared unit, which `validate/1`
  refuses) is left out.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.TimeRules.units(%{
      ...>   {"time_unit", "second"} => %{},
      ...>   {"time_unit", "round"} => %{"equals" => %{"amount" => 6, "unit" => "second"}},
      ...>   {"time_unit", "minute"} => %{"equals" => %{"amount" => 10, "unit" => "round"}}
      ...> })
      %{"minute" => 60, "round" => 6, "second" => 1}

  """
  @spec units(map()) :: %{String.t() => pos_integer()}
  def units(concept_metadata) do
    equals = equals_by_unit(concept_metadata)

    for {id, _} <- equals,
        factor = in_base_units(equals, id, []),
        is_integer(factor),
        into: %{},
        do: {id, factor}
  end

  defp equals_by_unit(concept_metadata) do
    for {{@time_unit_type, id}, meta} <- concept_metadata, into: %{} do
      case Map.get(meta, "equals") do
        %{"amount" => amount, "unit" => unit} -> {id, {amount, unit}}
        _ -> {id, nil}
      end
    end
  end

  # A unit whose chain loops or names an undeclared unit has no
  # conversion (nil). validate/1 refuses such systems, but other checks
  # read units/1 before it runs, so it must not loop.
  defp in_base_units(equals, id, seen) do
    cond do
      id in seen or not Map.has_key?(equals, id) -> nil
      equals[id] == nil -> 1
      true -> scale(equals[id], equals, [id | seen])
    end
  end

  defp scale({amount, unit}, equals, seen) do
    case in_base_units(equals, unit, seen) do
      factor when is_integer(factor) and is_integer(amount) -> amount * factor
      _ -> nil
    end
  end

  @doc """
  The system's base unit (the one without `equals`), or `nil` for a system
  without time units.
  """
  @spec base_unit(map()) :: String.t() | nil
  def base_unit(concept_metadata) do
    Enum.find_value(concept_metadata, fn
      {{@time_unit_type, id}, meta} -> unless Map.has_key?(meta, "equals"), do: id
      _ -> nil
    end)
  end

  @doc """
  Converts `amount` of `unit` to base units, given `units/1`.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.TimeRules.to_base(%{"second" => 1, "round" => 6}, 10, "round")
      {:ok, 60}
      iex> ExTTRPGDev.RuleSystem.TimeRules.to_base(%{"second" => 1}, 1, "hour")
      {:error, {:unknown_time_unit, "hour"}}

  """
  @spec to_base(%{String.t() => pos_integer()}, integer(), term()) ::
          {:ok, integer()} | {:error, {:unknown_time_unit, term()}}
  def to_base(units, amount, unit) do
    case Map.fetch(units, unit) do
      {:ok, factor} -> {:ok, amount * factor}
      :error -> {:error, {:unknown_time_unit, unit}}
    end
  end

  @doc """
  Parses an amount of time, `%{"amount" => n, "unit" => id}` with `n` a
  positive integer (as `lasts` and `takes` give it), into base units,
  given `units/1`.

  Returns `{:ok, base_units}` or `{:error, reason}`, where `reason` is
  `:no_time_units` (the system declares none), `{:invalid_amount, value}`
  or `{:unknown_time_unit, unit}`.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.TimeRules.parse_amount(
      ...>   %{"amount" => 2, "unit" => "round"},
      ...>   %{"second" => 1, "round" => 6}
      ...> )
      {:ok, 12}

  """
  @spec parse_amount(term(), %{String.t() => pos_integer()}) ::
          {:ok, pos_integer()} | {:error, term()}
  def parse_amount(_value, units) when units == %{}, do: {:error, :no_time_units}

  def parse_amount(%{"amount" => amount, "unit" => unit} = value, units)
      when map_size(value) == 2 and is_integer(amount) and amount >= 1,
      do: to_base(units, amount, unit)

  def parse_amount(value, _units), do: {:error, {:invalid_amount, value}}

  @doc """
  Describes an error from `parse_amount/2` for a message, given where the
  amount came from.
  """
  @spec describe_amount_error(String.t(), term()) :: String.t()
  def describe_amount_error(path, :no_time_units),
    do: "#{path} is an amount of time, but the system declares no #{@time_unit_type}"

  def describe_amount_error(path, {:invalid_amount, value}) do
    "#{path} must be {amount, unit} with a positive integer amount, got: #{inspect(value)}"
  end

  def describe_amount_error(path, {:unknown_time_unit, unit}),
    do: "#{path} names #{inspect(unit)}, which isn't a declared #{@time_unit_type}"

  @doc """
  Checks the system's time units: every `equals` is `{amount, unit}` with a
  positive integer amount and a declared unit, exactly one unit has no
  `equals` (the base unit), and no chain of `equals` loops. A time unit is
  never active, so it may not declare `contributes`.

  Returns `:ok` (also for a system without time units) or
  `{:error, {:invalid_time_unit, message}}`.
  """
  @spec validate(map()) :: :ok | {:error, term()}
  def validate(concept_metadata) do
    units = for {{@time_unit_type, id}, meta} <- Enum.sort(concept_metadata), do: {id, meta}

    ids = MapSet.new(units, &elem(&1, 0))

    checks = [
      fn -> Enum.find_value(units, fn {id, meta} -> check_unit(id, meta, ids) end) end,
      fn -> check_one_base(units) end,
      fn -> check_no_cycle(concept_metadata) end
    ]

    if units == [], do: :ok, else: Enum.find_value(checks, :ok, & &1.())
  end

  defp check_unit(id, meta, ids) do
    path = "#{@time_unit_type}('#{id}')"

    cond do
      Map.has_key?(meta, "contributes") ->
        unit_error(
          "#{path}.contributes would never apply: a time unit is never an active concept"
        )

      not Map.has_key?(meta, "equals") ->
        nil

      true ->
        check_equals(path <> ".equals", meta["equals"], ids)
    end
  end

  defp check_equals(path, %{"amount" => amount, "unit" => unit} = equals, ids)
       when map_size(equals) == 2 do
    cond do
      not (is_integer(amount) and amount >= 1) ->
        unit_error("#{path}.amount must be a positive integer, got: #{inspect(amount)}")

      not MapSet.member?(ids, unit) ->
        unit_error(
          "#{path}.unit names #{inspect(unit)}, which isn't a declared #{@time_unit_type}"
        )

      true ->
        nil
    end
  end

  defp check_equals(path, other, _ids),
    do: unit_error("#{path} must be a table of amount and unit, got: #{inspect(other)}")

  defp check_one_base(units) do
    case for({id, meta} <- units, not Map.has_key?(meta, "equals"), do: id) do
      [_base] ->
        nil

      [] ->
        unit_error(
          "no #{@time_unit_type} is the base unit: exactly one must have no equals, " <>
            "and every other unit is a whole multiple of another"
        )

      bases ->
        unit_error(
          "#{length(bases)} #{@time_unit_type}s have no equals (#{Enum.join(bases, ", ")}): " <>
            "exactly one may, the base unit; give the others an equals"
        )
    end
  end

  # With one base unit and every equals naming a declared unit, a unit's
  # chain either reaches the base or loops.
  defp check_no_cycle(concept_metadata) do
    equals = equals_by_unit(concept_metadata)

    equals
    |> Map.keys()
    |> Enum.sort()
    |> Enum.find_value(fn id ->
      case chain(equals, id, [id]) do
        :ok -> nil
        {:cycle, path} -> unit_error("equals loops: #{Enum.join(path, " = ")}")
      end
    end)
  end

  defp chain(equals, id, seen) do
    case equals[id] do
      nil ->
        :ok

      {_amount, next} ->
        if next in seen,
          do: {:cycle, Enum.reverse([next | seen])},
          else: chain(equals, next, [next | seen])
    end
  end

  defp unit_error(message), do: {:error, {:invalid_time_unit, message}}
end
