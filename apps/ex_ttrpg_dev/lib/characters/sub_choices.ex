defmodule ExTTRPGDev.Characters.SubChoices do
  @moduledoc """
  The options of a concept's sub-choices: the raw list a choice declares,
  and the ones still valid for a character.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.valid_sub_choices/4`); this module hosts the
  implementation, shared by the pending-choice listing and resolution.
  """

  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.RuleSystem.TableRules

  @doc """
  The raw option list for a sub-choice definition.

  See `ExTTRPGDev.Characters.sub_choice_options/2` for documentation.
  """
  def options(concept_metadata, choice_def) do
    if TableRules.table_choice?(choice_def),
      do: [],
      else: declared_or_all_options(concept_metadata, choice_def)
  end

  @doc """
  The options of a sub-choice minus selections already made for same-type
  choices under the same scope.

  See `ExTTRPGDev.Characters.valid_sub_choices/4` for documentation.
  """
  def valid(concept_metadata, {scope_type, scope_id} = scope, choice_def, decisions) do
    choice_type = choice_def["type"]

    already_chosen =
      decisions
      |> Enum.filter(fn
        %Decision{scope: ^scope, choice: choice} ->
          cd = get_in(concept_metadata, [{scope_type, scope_id}, "choices", choice]) || %{}
          cd["type"] == choice_type

        _ ->
          false
      end)
      |> MapSet.new(& &1.selection)

    concept_metadata
    |> options(choice_def)
    |> Enum.reject(&MapSet.member?(already_chosen, &1))
  end

  # A choice's explicit `options` list wins; without one, every concept of
  # the choice's type is eligible.
  defp declared_or_all_options(concept_metadata, choice_def) do
    case choice_def["options"] do
      options when is_list(options) ->
        options

      _ ->
        choice_type = choice_def["type"]

        concept_metadata
        |> Enum.filter(fn {{t, _}, _} -> t == choice_type end)
        |> Enum.map(fn {{_, id}, _} -> id end)
        |> Enum.sort()
    end
  end
end
