defmodule ExTTRPGDev.RuleSystem.FormulaRules do
  @moduledoc """
  Parse-checks the formulas the graph is built from, so a typo fails the
  load instead of every later evaluation of a character:

  - a node's formula: a `formula` node's `formula`, an accumulator's
    `base`, a mapping's `input` (and so a resource's `max`, which the
    loader synthesizes as a formula node)
  - a contribution's `value` and `when`
  - a choice's `contributes_value`

  Graph building only pulls node references out of these to add edges, and
  never parses them. A bare variable (`overflow`, `roll`) is a parse error
  here: none of these formulas is evaluated with one bound.

  A node without its formula (`nil`) is left to the loader's
  missing-field warnings. `item.<field>` is substituted from the inventory
  item at evaluation, so it stands in as a number for parsing; which
  fields an item has isn't checked here.
  """

  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.Node

  @item_ref ~r/item\.(\w+)/

  @doc """
  `:ok`, or `{:error, {:invalid_formula, message}}` for the first formula
  that doesn't parse, naming the node or the contributing concept.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.{FormulaRules, Node}
      iex> FormulaRules.validate(%{{"stat", "might", "score"} => %Node{type: :formula, formula: "1 +"}}, [], %{})
      {:error, {:invalid_formula, "stat('might').score: \\"1 +\\" doesn't parse: unexpected end of formula"}}

  """
  @spec validate(map(), [Effect.t()], map()) :: :ok | {:error, {:invalid_formula, String.t()}}
  def validate(nodes, effects, concept_metadata) do
    error =
      Enum.find_value(nodes, &node_problem/1) ||
        Enum.find_value(effects, &effect_problem/1) ||
        Enum.find_value(concept_metadata, &choices_problem/1)

    if error, do: {:error, {:invalid_formula, error}}, else: :ok
  end

  defp node_problem({key, %Node{} = node}) do
    case node_formula(node) do
      nil -> nil
      formula -> formula_problem(ref(key), formula)
    end
  end

  defp node_formula(%Node{type: :formula, formula: formula}), do: formula
  defp node_formula(%Node{type: :accumulator, base: base}), do: base
  defp node_formula(%Node{type: :mapping, input: input}), do: input
  defp node_formula(_node), do: nil

  # A target that isn't a node key is refused while the graph is built.
  defp effect_problem(%Effect{source: source, target: target, value: value, when: condition})
       when is_tuple(target) do
    path = "#{source_ref(source)} contributing to #{ref(target)}"

    value_problem("#{path}: value", value) || when_problem("#{path}: when", condition)
  end

  defp effect_problem(%Effect{}), do: nil

  # Only an absent `when` is skipped: `when = false` is a TOML boolean, not
  # a formula, and would crash evaluation like any other non-string.
  defp when_problem(_path, nil), do: nil
  defp when_problem(path, condition), do: formula_problem(path, condition)

  defp choices_problem({{type_id, concept_id}, meta}) do
    case Map.get(meta, "choices") do
      choices when is_map(choices) ->
        Enum.find_value(choices, fn
          {choice_id, %{"contributes_value" => value}} ->
            path = "#{type_id}('#{concept_id}').choices.#{choice_id}.contributes_value"
            value_problem(path, value)

          _ ->
            nil
        end)

      _ ->
        nil
    end
  end

  defp value_problem(_path, value) when is_number(value), do: nil
  defp value_problem(path, value) when is_binary(value), do: formula_problem(path, value)

  defp value_problem(path, value),
    do: "#{path} must be a number or a formula string, got: #{inspect(value)}"

  defp formula_problem(path, formula) when is_binary(formula) do
    case formula |> then(&Regex.replace(@item_ref, &1, "1")) |> Expression.parse() do
      {:ok, _ast} ->
        nil

      {:error, {:parse_error, message}} ->
        "#{path}: #{inspect(formula)} doesn't parse: #{message}"
    end
  end

  defp formula_problem(path, formula),
    do: "#{path} must be a formula string, got: #{inspect(formula)}"

  defp ref({type_id, concept_id, field}), do: "#{type_id}('#{concept_id}').#{field}"

  defp source_ref({type_id, concept_id}), do: "#{type_id}('#{concept_id}')"
  defp source_ref({_type_id, _concept_id, _field} = key), do: ref(key)
  defp source_ref(nil), do: "a contribution"
end
