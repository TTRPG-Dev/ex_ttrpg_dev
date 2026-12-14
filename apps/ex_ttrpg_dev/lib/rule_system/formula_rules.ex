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
  missing-field warnings. `item.<field>` is substituted at evaluation only
  in a contribution from a concept of an inventory type (from the item
  carried), so there, and only there, it stands in as a number for
  parsing; which fields an item has isn't checked here. Anywhere else it
  is never substituted, so it fails to parse.
  """

  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.Node

  @item_ref ~r/item\.(\w+)/

  @doc """
  `:ok`, or `{:error, {:invalid_formula, message}}` for the first formula
  that doesn't parse, naming the node or the contributing concept.
  `item_types` are the inventory types, whose contributions may read
  `item.<field>`.

  ## Examples

      iex> alias ExTTRPGDev.RuleSystem.{FormulaRules, Node}
      iex> FormulaRules.validate(%{{"stat", "might", "score"} => %Node{type: :formula, formula: "1 +"}}, [], %{}, [])
      {:error, {:invalid_formula, "stat('might').score: \\"1 +\\" doesn't parse: unexpected end of formula"}}

  """
  @spec validate(map(), [Effect.t()], map(), [String.t()]) ::
          :ok | {:error, {:invalid_formula, String.t()}}
  def validate(nodes, effects, concept_metadata, item_types) do
    error =
      Enum.find_value(nodes, &node_problem/1) ||
        Enum.find_value(effects, &effect_problem(&1, item_types)) ||
        Enum.find_value(concept_metadata, &choices_problem/1)

    if error, do: {:error, {:invalid_formula, error}}, else: :ok
  end

  defp node_problem({key, %Node{} = node}) do
    case node_formula(node) do
      nil -> nil
      formula -> formula_problem(ref(key), formula, false)
    end
  end

  defp node_formula(%Node{type: :formula, formula: formula}), do: formula
  defp node_formula(%Node{type: :accumulator, base: base}), do: base
  defp node_formula(%Node{type: :mapping, input: input}), do: input
  defp node_formula(_node), do: nil

  # A target that isn't a node key is refused while the graph is built.
  defp effect_problem(
         %Effect{source: source, target: target, value: value, when: condition},
         item_types
       )
       when is_tuple(target) do
    path = "#{source_ref(source)} contributing to #{ref(target)}"
    item_refs? = item_source?(source, item_types)

    value_problem("#{path}: value", value, item_refs?) ||
      when_problem("#{path}: when", condition, item_refs?)
  end

  defp effect_problem(%Effect{}, _item_types), do: nil

  defp item_source?({type, _id}, item_types), do: type in item_types
  defp item_source?(_source, _item_types), do: false

  # Only an absent `when` is skipped: `when = false` is a TOML boolean, not
  # a formula, and would crash evaluation like any other non-string.
  defp when_problem(_path, nil, _item_refs?), do: nil
  defp when_problem(path, condition, item_refs?), do: formula_problem(path, condition, item_refs?)

  defp choices_problem({{type_id, concept_id}, meta}) do
    case Map.get(meta, "choices") do
      choices when is_map(choices) ->
        Enum.find_value(choices, fn
          {choice_id, %{"contributes_value" => value}} ->
            path = "#{type_id}('#{concept_id}').choices.#{choice_id}.contributes_value"
            value_problem(path, value, false)

          _ ->
            nil
        end)

      _ ->
        nil
    end
  end

  defp value_problem(_path, value, _item_refs?) when is_number(value), do: nil

  defp value_problem(path, value, item_refs?) when is_binary(value),
    do: formula_problem(path, value, item_refs?)

  defp value_problem(path, value, _item_refs?),
    do: "#{path} must be a number or a formula string, got: #{inspect(value)}"

  defp formula_problem(path, formula, item_refs?) when is_binary(formula) do
    parsed = if item_refs?, do: Regex.replace(@item_ref, formula, "1"), else: formula

    case Expression.parse(parsed) do
      {:ok, _ast} ->
        nil

      {:error, {:parse_error, message}} ->
        "#{path}: #{inspect(formula)} doesn't parse: #{message}"
    end
  end

  defp formula_problem(path, formula, _item_refs?),
    do: "#{path} must be a formula string, got: #{inspect(formula)}"

  defp ref({type_id, concept_id, field}), do: "#{type_id}('#{concept_id}').#{field}"

  defp source_ref({type_id, concept_id}), do: "#{type_id}('#{concept_id}')"
  defp source_ref({_type_id, _concept_id, _field} = key), do: ref(key)
  defp source_ref(nil), do: "a contribution"
end
