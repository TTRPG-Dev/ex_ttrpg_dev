defmodule ExTTRPGDev.RuleSystem.WildcardContributions do
  @moduledoc """
  Contributions whose target names every concept of a type,
  `type(*).field`, narrowed by an optional `filter` on their metadata (see
  "Wildcard contribution targets" below).

  The loader expands each into one effect per matching concept once every
  concept and node is known, so evaluation only ever sees ordinary effects.

  ## Wildcard contribution targets

  A `contributes` entry's `"target"` may name every concept of a type,
  `"type(*).field"`, instead of one. It contributes to that field on every
  concept of the type that has it as a node (concepts without it are
  skipped, so `equipment(*).attack_bonus` reaches weapons and not armor),
  narrowed by an optional `"filter"`: a table of plain values, each of
  which must equal the concept's metadata value under its key, or be one
  of its values when that is a list.

  ```toml
  [[fighting_style.archery.contributes]]
  target = "equipment(*).attack_bonus"
  filter = {weapon_type = "ranged"}
  value = 2
  ```

  The loader expands it into one effect per matching concept, with the
  entry's `"value"`, `"when"` and `"first_class_only"`. The load fails with
  `{:error, {:invalid_contribution, message}}` when a wildcard matches no
  concept, when a `"filter"` isn't a table of plain values, and on a
  `"filter"` with a target that isn't a wildcard.
  """

  alias ExTTRPGDev.RuleSystem.{Effect, Vocabulary}

  @wildcard_pattern ~r/^(\w+)\(\*\)\.(\w+)$/

  @doc """
  Parses a wildcard target into `{:ok, {type_id, field_name}}`, or
  `:error` for anything else.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.WildcardContributions.parse_target("equipment(*).attack_bonus")
      {:ok, {"equipment", "attack_bonus"}}

      iex> ExTTRPGDev.RuleSystem.WildcardContributions.parse_target("equipment('club').attack_bonus")
      :error

  """
  @spec parse_target(term()) :: {:ok, {String.t(), String.t()}} | :error
  def parse_target(target) when is_binary(target) do
    case Regex.run(@wildcard_pattern, target, capture: :all_but_first) do
      [type_id, field_name] -> {:ok, {type_id, field_name}}
      nil -> :error
    end
  end

  def parse_target(_target), do: :error

  @doc """
  Adds an effect for every concept each wildcard contribution matches to
  `data.effects`: concepts of the target type with the target field as a
  node, whose metadata matches the `filter`.

  Fails with `{:error, {:invalid_contribution, message}}` on a wildcard
  that matches no concept, a `filter` that isn't a table of plain values,
  or a `filter` on a contribution whose target isn't a wildcard.
  """
  @spec expand(map()) :: {:ok, map()} | {:error, {:invalid_contribution, String.t()}}
  def expand(%{concept_metadata: concept_metadata, nodes: nodes} = data) do
    concept_metadata
    |> Enum.sort()
    |> Enum.flat_map(fn {source, meta} ->
      meta |> Map.get("contributes") |> entries() |> Enum.map(&{source, &1})
    end)
    |> Enum.reduce_while({:ok, []}, fn {source, entry}, {:ok, acc} ->
      case expand_entry(source, entry, {concept_metadata, nodes}) do
        {:ok, effects} -> {:cont, {:ok, [effects | acc]}}
        {:error, message} -> {:halt, {:error, {:invalid_contribution, message}}}
      end
    end)
    |> case do
      {:ok, expanded} ->
        {:ok, %{data | effects: data.effects ++ List.flatten(Enum.reverse(expanded))}}

      error ->
        error
    end
  end

  defp entries(list) when is_list(list), do: Enum.filter(list, &is_map/1)
  defp entries(_other), do: []

  defp expand_entry(source, %{"target" => target} = entry, known) do
    case {parse_target(target), Map.fetch(entry, filter_key())} do
      {{:ok, type_and_field}, filter} ->
        with {:ok, filter} <- check_filter(source, target, filter) do
          type_and_field
          |> matching_targets(filter, known)
          |> effects(source, entry, filter)
        end

      {:error, {:ok, _filter}} ->
        {:error,
         "#{describe(source)} contributes to #{inspect(target)} with a \"#{filter_key()}\", " <>
           "which only narrows a wildcard target such as \"type(*).field\""}

      {:error, :error} ->
        {:ok, []}
    end
  end

  defp expand_entry(_source, _entry, _known), do: {:ok, []}

  defp matching_targets({type_id, field}, filter, {concept_metadata, nodes}) do
    concept_metadata
    |> Enum.filter(fn {{type, id}, meta} ->
      type == type_id and Map.has_key?(nodes, {type, id, field}) and filter_matches?(meta, filter)
    end)
    |> Enum.map(fn {{type, id}, _meta} -> {type, id, field} end)
    |> Enum.sort()
  end

  defp effects([], source, %{"target" => target}, filter) do
    {:ok, {type_id, field}} = parse_target(target)

    {:error,
     "#{describe(source)} contributes to #{inspect(target)}" <>
       filter_text(filter) <> ", which matches no #{type_id} concept with a #{field} node"}
  end

  defp effects(targets, source, entry, _filter),
    do: {:ok, Enum.map(targets, &effect(source, entry, &1))}

  defp effect(source, entry, target) do
    %Effect{
      source: source,
      target: target,
      value: entry["value"],
      when: entry["when"],
      class_role: if(entry["first_class_only"] == true, do: :first)
    }
  end

  # Every key must match: equal to the concept's value, or one of its
  # values when the concept's is a list (`properties = ["finesse"]`).
  defp filter_matches?(meta, filter) do
    Enum.all?(filter, fn {key, wanted} ->
      case Map.get(meta, key) do
        values when is_list(values) -> wanted in values
        value -> value == wanted
      end
    end)
  end

  defp check_filter(_source, _target, :error), do: {:ok, %{}}

  defp check_filter(source, target, {:ok, filter}) do
    if is_map(filter) and Enum.all?(Map.values(filter), &plain_value?/1) do
      {:ok, filter}
    else
      {:error,
       "#{describe(source)} contributes to #{inspect(target)} with \"#{filter_key()}\" " <>
         "#{inspect(filter)}; it must be a table of plain values, such as " <>
         "{weapon_type = \"ranged\"}"}
    end
  end

  defp plain_value?(value), do: is_binary(value) or is_number(value) or is_boolean(value)

  defp filter_text(filter) when map_size(filter) == 0, do: ""
  defp filter_text(filter), do: " filtered by #{inspect(filter)}"

  defp describe({type_id, concept_id}), do: "#{type_id}('#{concept_id}')"

  defp filter_key, do: Vocabulary.contribution_filter_key()
end
