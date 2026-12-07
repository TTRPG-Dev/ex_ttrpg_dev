defmodule ExTTRPGDev.RuleSystem.InstanceRules do
  @moduledoc """
  Reads and validates the concepts a character can be instantiated from:
  those with `fixed_values` (see "Instantiable concepts" in
  `ExTTRPGDev.RuleSystem.Loader`).

  `validate/2` runs when the graph is built, so a creature that leaves a
  generated node out, or names one that doesn't exist, fails the load
  instead of an instantiation at the table. The readers assume validated
  metadata.
  """

  alias ExTTRPGDev.RuleSystem.{Expression, Node}

  @doc """
  Checks every concept's `fixed_values` and `decisions` against the
  system's nodes and concepts.

  Returns `:ok`, or `{:error, {:invalid_instantiable_concept, message}}`
  for the first problem found.
  """
  @spec validate(map(), map()) :: :ok | {:error, {:invalid_instantiable_concept, String.t()}}
  def validate(nodes, concept_metadata) do
    generated =
      for {key, %Node{type: :generated}} <- nodes, into: MapSet.new(), do: key

    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {key, meta} ->
      case check_concept(key, meta, generated, concept_metadata) do
        :ok -> nil
        {:error, message} -> {:error, {:invalid_instantiable_concept, message}}
      end
    end)
  end

  @doc "Whether a character can be instantiated from a concept's metadata."
  @spec instantiable?(map()) :: boolean()
  def instantiable?(meta), do: Map.has_key?(meta, "fixed_values")

  @doc """
  An instantiable concept's fixed values, as generated values:
  `%{{type_id, concept_id, field} => integer}`.
  """
  @spec fixed_values(map()) :: %{optional({String.t(), String.t(), String.t()}) => integer()}
  def fixed_values(meta) do
    Map.new(meta["fixed_values"], fn {ref, value} ->
      {:ok, key} = Expression.parse_ref(ref)
      {key, value}
    end)
  end

  @doc """
  An instantiable concept's decisions, as `{choice, selection}` pairs, in
  the order the concept lists them.
  """
  @spec decisions(map()) :: [{String.t(), String.t()}]
  def decisions(meta) do
    meta
    |> Map.get("decisions", [])
    |> Enum.map(fn %{"choice" => choice, "selection" => selection} -> {choice, selection} end)
  end

  defp check_concept({type, id}, meta, generated, concept_metadata) do
    path = "#{type}('#{id}')"

    cond do
      instantiable?(meta) ->
        with :ok <- check_fixed_values(path, meta["fixed_values"], generated) do
          check_decisions(path, Map.get(meta, "decisions", []), concept_metadata)
        end

      Map.has_key?(meta, "decisions") ->
        {:error,
         "#{path} has decisions but no fixed_values; decisions are made for a character " <>
           "instantiated from the concept, so they need its fixed_values"}

      true ->
        :ok
    end
  end

  # Every generated node must be fixed, so instantiating never rolls.
  defp check_fixed_values(path, values, generated) when is_map(values) do
    with :ok <- check_each_fixed_value(path, values, generated) do
      fixed = values |> Map.keys() |> Enum.map(&elem(Expression.parse_ref(&1), 1)) |> MapSet.new()

      case generated |> MapSet.difference(fixed) |> Enum.sort() do
        [] ->
          :ok

        missing ->
          {:error,
           "#{path}.fixed_values leaves out generated node(s) " <>
             Enum.map_join(missing, ", ", &ref/1) <>
             "; every generated node needs a value, since an instantiated character isn't rolled"}
      end
    end
  end

  defp check_fixed_values(path, values, _generated) do
    {:error, "#{path}.fixed_values must be a table of node references, got: #{inspect(values)}"}
  end

  defp check_each_fixed_value(path, values, generated) do
    values
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {ref, value} ->
      case check_fixed_value(path, ref, value, generated) do
        :ok -> nil
        error -> error
      end
    end)
  end

  defp check_fixed_value(path, ref, value, generated) do
    case Expression.parse_ref(ref) do
      :error ->
        {:error,
         "#{path}.fixed_values key #{inspect(ref)} isn't a node reference; " <>
           "expected \"type('id').field\""}

      {:ok, key} ->
        cond do
          not MapSet.member?(generated, key) ->
            {:error,
             "#{path}.fixed_values names #{ref}, which isn't a generated node; " <>
               "only generated nodes take fixed values"}

          not is_integer(value) ->
            {:error,
             "#{path}.fixed_values #{ref} must be an integer, as a rolled value is, " <>
               "got: #{inspect(value)}"}

          true ->
            :ok
        end
    end
  end

  defp check_decisions(path, decisions, concept_metadata) when is_list(decisions) do
    decisions
    |> Enum.with_index(1)
    |> Enum.find_value(:ok, fn {decision, n} ->
      case check_decision("#{path}.decisions[#{n}]", decision, concept_metadata) do
        :ok -> nil
        error -> error
      end
    end)
  end

  defp check_decisions(path, decisions, _concept_metadata) do
    {:error, "#{path}.decisions must be a list, got: #{inspect(decisions)}"}
  end

  defp check_decision(path, %{"choice" => choice, "selection" => selection}, concept_metadata)
       when is_binary(choice) and is_binary(selection) do
    if Map.has_key?(concept_metadata, {choice, selection}),
      do: :ok,
      else: {:error, "#{path} selects #{choice}('#{selection}'), which isn't defined"}
  end

  defp check_decision(path, decision, _concept_metadata) do
    {:error,
     "#{path} must be {choice = type_id, selection = concept_id}, got: #{inspect(decision)}"}
  end

  defp ref({type, id, field}), do: "#{type}('#{id}').#{field}"
end
