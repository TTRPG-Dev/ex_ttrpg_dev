defmodule ExTTRPGDev.RuleSystem.AppliedRules do
  @moduledoc """
  Reads and validates a system's appliable concepts (see "Applied
  concepts" in `ExTTRPGDev.RuleSystem.Loader`): which concept types can be
  applied to a character, how many levels a concept has, and the nodes
  the loader synthesizes on them.

  The readers tolerate the partial module maps hand-built systems carry,
  and assume metadata the loader has validated.
  """

  alias ExTTRPGDev.RuleSystem.{Effect, Vocabulary}

  @levels_key Vocabulary.levels_key()

  @doc """
  The system's appliable concept types, from its module (a
  `ExTTRPGDev.RuleSystem.RuleModule`, or anything carrying one under
  `:module`). Empty when it declares none.
  """
  @spec appliable_types(term()) :: [String.t()]
  def appliable_types(%{module: module}), do: appliable_types(module)
  def appliable_types(%{appliable_concept_types: types}) when is_list(types), do: types
  def appliable_types(_), do: []

  @doc "Whether concepts of `type_id` can be applied in the system."
  @spec appliable?(term(), String.t()) :: boolean()
  def appliable?(system_or_module, type_id), do: type_id in appliable_types(system_or_module)

  @doc """
  How many levels an appliable concept has (its `levels` key), or `nil`
  for a concept that is applied or not.
  """
  @spec levels(map()) :: pos_integer() | nil
  def levels(meta), do: Map.get(meta, @levels_key)

  @doc """
  Checks a concept's `levels` key: absent, or a positive integer. Returns
  `:ok` or `{:error, {:invalid_levels, message}}`.
  """
  @spec check_levels(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def check_levels(type_id, concept_id, meta) do
    case levels(meta) do
      nil ->
        :ok

      n when is_integer(n) and n >= 1 ->
        :ok

      other ->
        {:error,
         {:invalid_levels,
          "#{type_id}('#{concept_id}').#{@levels_key} must be a positive integer, " <>
            "got: #{inspect(other)}"}}
    end
  end

  @doc """
  Checks that no content contributes to the nodes the loader synthesizes
  on appliable concepts (`level`, `applied`): through a `contributes` entry
  or `metadata_contributions` (`effects`), or a choice's
  `contributes_field`.

  Those nodes report whether the character has the concept applied, which
  only applying and removing it may change: a contribution would make a
  concept read as applied while its effects don't apply. Returns `:ok` or
  `{:error, {:applied_field_contribution, message}}`.
  """
  @spec validate_contributions([Effect.t()], map(), [String.t()]) :: :ok | {:error, term()}
  def validate_contributions(effects, concept_metadata, appliable_types) do
    reserved = MapSet.new(Map.values(Vocabulary.applied_fields()))
    reserved? = fn type, field -> type in appliable_types and MapSet.member?(reserved, field) end

    effect_error =
      Enum.find_value(effects, fn %Effect{target: target} = effect ->
        with {type, id, field} <- target,
             true <- reserved?.(type, field) do
          contribution_error("#{type}('#{id}').#{field}", describe_source(effect))
        else
          _ -> nil
        end
      end)

    effect_error || choice_contribution_error(concept_metadata, reserved?) || :ok
  end

  defp choice_contribution_error(concept_metadata, reserved?) do
    offending =
      for {{type_id, concept_id}, meta} <- Enum.sort(concept_metadata),
          {choice_id, %{"type" => target_type, "contributes_field" => field}} <-
            Enum.sort(Map.get(meta, "choices", %{})),
          reserved?.(target_type, field),
          do: {"#{type_id}('#{concept_id}').choices.#{choice_id}", "#{target_type}(...).#{field}"}

    case offending do
      [{source, ref} | _] -> contribution_error(ref, source)
      [] -> nil
    end
  end

  defp describe_source(%Effect{source: {type_id, concept_id}}), do: "#{type_id}('#{concept_id}')"
  defp describe_source(%Effect{source: source}), do: inspect(source)

  defp contribution_error(ref, source) do
    {:error,
     {:applied_field_contribution,
      "#{source} contributes to #{ref}, which reports whether the concept is applied; " <>
        "apply the concept to the character instead"}}
  end
end
