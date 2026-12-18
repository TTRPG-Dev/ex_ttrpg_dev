defmodule ExTTRPGDev.RuleSystem.RolledActionRules do
  @moduledoc """
  Reads and validates rolled outcome actions: resource actions that roll
  dice and apply the first outcome whose `when` holds (see "Rolled outcome
  actions" below).

  The checks run as part of `ExTTRPGDev.RuleSystem.ResourceRules.validate/3`,
  so a mistake fails the load. The readers assume validated metadata.

  ## Rolled outcome actions

  Instead of `spends` (and `restores` / `applies`), an action may roll
  dice and apply the first of its outcomes that matches: a "roll, then
  tally" mechanic such as a death saving throw. Declaring both shapes, or
  neither, fails the load.

  - `"roll"` *(required)* — dice notation (`"1d20"`), a formula
    producing dice (`"dice(1, 20) + 2"`), or `{id = roll, target =
    concept}`: one of the system's `roll` concepts, made for a concept of
    its `target_type` as `ExTTRPGDev.Characters.roll!/4` makes it, with
    its bonus and the character's roll modifiers. A death saving throw
    made as the system's saving throw gets what helps every saving throw.
    The load fails on an unknown roll, a target that isn't one of its
    target type's concepts, or a target without the `dice_field` or
    `bonus_field` the roll reads.
  - `"outcomes"` *(non-empty list of tables, required)* — checked in
    order. Each has:
    - `"when"` *(formula string, required)* — the outcome applies when
      it's truthy (`"true"` for a fallback). It may read two bare
      variables: `roll`, the natural roll (the dice summed before any
      modifier; for a made roll, the kept dice after rerolls and
      minimums), and `total`, with the dice's modifier and the made
      roll's bonus. Either anywhere else is a parse error.
    - `"spend"` *(`{resource = id, amount = n}`, optional)* — a positive
      integer to spend. It stops at 0 rather than failing, so a natural 1
      counts two failures even with one left.
    - `"restore"` *(`{resource = id, amount = formula}`, optional)* — as
      an exchange's `restores`.

  `during` and `available_when` work as on an exchange. The outcome's
  spend, then its restore, run the hooks they trigger. If no outcome
  matches, nothing changes. Roll modifiers (`roll_modifiers`) apply only
  to a made roll.

  ```toml
  [resource_action.death_save]
  available_when = "resource('hit_points').current == 0"
  roll = {id = "saving_throw", target = "death"}  # or plain "1d20"
  outcomes = [                                  # first match wins
    {when = "roll == 20", restore = {resource = "hit_points", amount = 1}},
    {when = "roll == 1",  spend = {resource = "death_save_failures", amount = 2}},
    {when = "total >= 10", spend = {resource = "death_save_successes", amount = 1}},
    {when = "true",       spend = {resource = "death_save_failures", amount = 1}},
  ]
  ```
  """

  alias ExTTRPGDev.RuleSystem.{Dice, ResourceRules, Vocabulary}

  @outcome_keys ~w(when spend restore)
  @made_roll_keys ~w(id target)
  @roll_type Vocabulary.roll_type()

  @typedoc """
  What a rolled action rolls: dice notation or a formula producing dice,
  or `{roll_id, concept_id}`, one of the system's rolls made for a
  concept of its target type (as `ExTTRPGDev.Characters.roll!/4` makes
  it, with its bonus and roll modifiers).
  """
  @type roll :: String.t() | {roll_id :: String.t(), concept_id :: String.t()}

  @typedoc "A parsed outcome."
  @type outcome :: %{
          when: String.t(),
          spend: {resource_id :: String.t(), pos_integer()} | nil,
          restore: {resource_id :: String.t(), String.t() | non_neg_integer()} | nil
        }

  @doc "An action's `roll`, parsed."
  @spec roll(String.t() | map()) :: roll()
  def roll(%{"id" => roll_id, "target" => concept_id}), do: {roll_id, concept_id}
  def roll(roll) when is_binary(roll), do: roll

  @doc "An action's `outcomes`, parsed, in declaration order."
  @spec outcomes([map()]) :: [outcome()]
  def outcomes(outcomes) do
    Enum.map(outcomes, fn outcome ->
      %{
        when: outcome["when"],
        spend: ResourceRules.parse_restores(outcome["spend"]),
        restore: ResourceRules.parse_restores(outcome["restore"])
      }
    end)
  end

  @doc false
  # Checks a rolled action's `roll` and `outcomes`. `known` is what
  # ResourceRules.validate/3 builds. Returns nil or an error.
  def check(path, meta, known) do
    check_roll(path <> ".roll", Map.get(meta, "roll"), known) ||
      check_outcomes(path <> ".outcomes", Map.get(meta, "outcomes"), known)
  end

  # Dice notation, or a formula producing dice (whose result type isn't
  # known until it's evaluated, so a formula giving a number fails at the
  # table).
  defp check_roll(path, roll, known) when is_binary(roll) do
    case Dice.parse(roll) do
      {:ok, _dice} -> nil
      {:error, _} -> ResourceRules.check_formula(path, roll, known, :invalid_resource_action)
    end
  end

  defp check_roll(path, %{} = roll, known) do
    extra = roll |> Map.keys() |> Enum.reject(&(&1 in @made_roll_keys)) |> Enum.sort()

    cond do
      extra != [] ->
        action_error("#{path} has unknown keys: #{Enum.join(extra, ", ")}")

      not (is_binary(roll["id"]) and is_binary(roll["target"])) ->
        action_error("#{path} needs id and target, each a concept ID, got: #{inspect(roll)}")

      true ->
        check_made_roll(path, {roll["id"], roll["target"]}, known)
    end
  end

  defp check_roll(path, nil, _known), do: action_error("#{path} is required with outcomes")

  defp check_roll(path, other, _known) do
    action_error(
      "#{path} must be dice notation, a formula, or {id = roll, target = concept}, " <>
        "got: #{inspect(other)}"
    )
  end

  # One of the system's rolls, for a concept of its target type that has
  # the fields the roll reads. Whether a dice_field resolves to dice is
  # only known at the table, where Rolls.make/4 raises as roll!/4 does.
  defp check_made_roll(path, {roll_id, concept_id}, known) do
    case Map.fetch(known.concepts, {@roll_type, roll_id}) do
      {:ok, meta} ->
        type_id = meta["target_type"]

        if Map.has_key?(known.concepts, {type_id, concept_id}) do
          check_roll_fields(path, {roll_id, meta}, {type_id, concept_id}, known)
        else
          action_error(
            "#{path}.target: roll #{inspect(roll_id)} targets #{type_id} concepts, " <>
              "and #{type_id}('#{concept_id}') is not one"
          )
        end

      :error ->
        action_error("#{path}.id: no #{@roll_type} #{inspect(roll_id)} is defined")
    end
  end

  # The bonus is a node; the dice may be a node or the concept's metadata
  # (typed entries such as a weapon's `damages`).
  defp check_roll_fields(path, {roll_id, meta}, {type_id, concept_id} = concept, known) do
    node? = &Map.has_key?(known.nodes, {type_id, concept_id, &1})
    metadata? = &Map.has_key?(Map.get(known.concepts, concept, %{}), &1)

    [{meta["dice_field"], &(node?.(&1) or metadata?.(&1))}, {meta["bonus_field"], node?}]
    |> Enum.reject(fn {field, defined?} -> is_nil(field) or defined?.(field) end)
    |> Enum.map(&elem(&1, 0))
    |> case do
      [] ->
        nil

      [field | _] ->
        action_error(
          "#{path}.target: roll #{inspect(roll_id)} reads #{type_id}('#{concept_id}').#{field}, " <>
            "which isn't defined"
        )
    end
  end

  defp check_outcomes(path, [_ | _] = outcomes, known) do
    outcomes
    |> Enum.with_index(1)
    |> Enum.find_value(fn {outcome, n} -> check_outcome("#{path}[#{n}]", outcome, known) end)
  end

  defp check_outcomes(path, nil, _known), do: action_error("#{path} is required with roll")

  defp check_outcomes(path, other, _known),
    do: action_error("#{path} must be a non-empty list of tables, got: #{inspect(other)}")

  defp check_outcome(path, outcome, known) when is_map(outcome) do
    extra = outcome |> Map.keys() |> Enum.reject(&(&1 in @outcome_keys)) |> Enum.sort()

    if extra == [] do
      Enum.find_value(
        [
          {"when", &check_when/3},
          {"spend", &check_spend/3},
          {"restore", &ResourceRules.check_restores/3}
        ],
        fn {key, check} -> check.("#{path}.#{key}", outcome[key], known) end
      )
    else
      action_error("#{path} has unknown keys: #{Enum.join(extra, ", ")}")
    end
  end

  defp check_outcome(path, other, _known),
    do: action_error("#{path} must be a table, got: #{inspect(other)}")

  defp check_when(path, formula, known) when is_binary(formula) do
    known =
      Map.put(known, :variables, [Vocabulary.roll_variable(), Vocabulary.total_variable()])

    ResourceRules.check_formula(path, formula, known, :invalid_resource_action)
  end

  defp check_when(path, nil, _known),
    do: action_error(~s|#{path} is required (use "true" for an outcome that always applies)|)

  defp check_when(path, other, _known),
    do: action_error("#{path} must be a formula string, got: #{inspect(other)}")

  defp check_spend(_path, nil, _known), do: nil
  defp check_spend(path, spend, known), do: ResourceRules.check_spends(path, spend, known)

  defp action_error(message), do: {:error, {:invalid_resource_action, message}}
end
