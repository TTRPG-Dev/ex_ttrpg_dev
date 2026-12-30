defmodule ExTTRPGDev.Characters.ConceptChain do
  @moduledoc """
  A character's chain of concepts of one type: the root concept chosen for
  the type (a race), then each concept of the same type chosen under it
  (a subrace), and so on (a subrace's own sub-choice). Each refines the
  one before it, so a single-value field (a size, a speed) is read from
  the most specific concept in the chain that sets it: a subrace without
  a size has its race's, one with a size has its own.

  This applies to every field read through `field/4`; a schema doesn't
  mark which fields refine. A list field (languages, proficiencies)
  isn't read this way: every active concept's list counts, as character
  lists collect them.
  """

  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystem.TableRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The IDs of `character`'s chain of `type_id` concepts, root first. Empty
  when the character has no root decision of the type.

  A concept's same-type sub-choices are followed in choice ID order, so a
  concept refined by two of them continues with the first's chain, then
  the second's. A choice rolling on a table is followed when the entry it
  landed on is of the type.
  """
  @spec ids(LoadedSystem.t(), Character.t(), String.t()) :: [String.t()]
  def ids(%LoadedSystem{concept_metadata: concept_metadata}, %Character{} = character, type_id) do
    case Enum.find(character.decisions, &root_of?(&1, type_id)) do
      nil -> []
      %Decision{selection: id} -> chain(id, [], {character.decisions, concept_metadata, type_id})
    end
  end

  @doc """
  The value of `field` on the most specific concept of `character`'s
  `type_id` chain that sets it: `{:ok, value}`, or `:error` when none of
  them does.
  """
  @spec field(LoadedSystem.t(), Character.t(), String.t(), String.t()) :: {:ok, term()} | :error
  def field(%LoadedSystem{} = system, %Character{} = character, type_id, field) do
    system
    |> ids(character, type_id)
    |> Enum.reverse()
    |> Enum.find_value(:error, fn id ->
      case Map.fetch(Map.get(system.concept_metadata, {type_id, id}, %{}), field) do
        {:ok, value} -> {:ok, value}
        :error -> nil
      end
    end)
  end

  defp root_of?(%Decision{scope: nil, choice: type_id, selection: id}, type_id),
    do: is_binary(id)

  defp root_of?(_decision, _type_id), do: false

  # `ctx` is `{decisions, concept_metadata, type_id}`. `seen` stops a
  # chain that would lead back to a concept already in it; the graph
  # refuses such a choice, but a saved character can outlive the content
  # that allowed it.
  defp chain(id, seen, {_decisions, concept_metadata, type_id} = ctx) do
    seen = [id | seen]

    refinements =
      concept_metadata
      |> Map.get({type_id, id}, %{})
      |> Map.get("choices", %{})
      |> Enum.sort()
      |> Enum.flat_map(&continue_chain(refinement(&1, {type_id, id}, ctx), seen, ctx))

    [id | refinements]
  end

  defp continue_chain({type_id, next}, seen, {_decisions, _metadata, type_id} = ctx)
       when is_binary(next) do
    if next in seen, do: [], else: chain(next, seen, ctx)
  end

  defp continue_chain(_other, _seen, _ctx), do: []

  defp refinement({choice_id, choice_def}, scope, {decisions, concept_metadata, _type_id}) do
    case Enum.find(decisions, &(&1.scope == scope and &1.choice == choice_id)) do
      %Decision{selection: selection} when is_map(choice_def) ->
        TableRules.selected_concept(choice_def, selection, concept_metadata)

      _ ->
        nil
    end
  end
end
