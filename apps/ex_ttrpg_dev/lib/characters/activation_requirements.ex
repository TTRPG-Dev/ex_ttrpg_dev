defmodule ExTTRPGDev.Characters.ActivationRequirements do
  @moduledoc false
  # Holds item fields becoming true to their concepts' `requires` (see
  # ExTTRPGDev.RuleSystem.ActivationRules), for every operation that sets
  # one: Characters.add_item/5, set_item_field/5 and activate/5. Each
  # passes only the fields it turns true, never ones already true or
  # turned false, which are never gated.
  #
  # A refusal with an `on_refused` consequence applies it: the attempt
  # happened, only the activation didn't. The result goes up through the
  # operation (whose `with` passes it on) to Change.finish/3, which runs
  # the consequence's follow-up steps like any change's.

  alias ExTTRPGDev.Characters.AppliedConcept
  alias ExTTRPGDev.Characters.AppliedConcepts
  alias ExTTRPGDev.Characters.Change
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.ResourceUsage
  alias ExTTRPGDev.RuleSystem.ActivationRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @type activation :: {{String.t(), String.t()}, String.t()}

  @doc false
  # Checks each `{concept, field}` in `activations` against `character`
  # as it is, in order, stopping at the first unmet. The character is
  # evaluated once, and only when one of them has a requirement. Returns
  # `:ok`, or for the first unmet:
  #
  # - `{:refused, changed, reason, consequence}` when it declares
  #   `on_refused`: `changed` is a %Change{} to the character with the
  #   consequence applied and `consequence` is `:applied`, or `changed` is
  #   the character and `consequence` is `{:not_applied, why}` (applying
  #   it failed, or changed nothing: `:no_change`)
  # - `{:error, reason}` otherwise
  #
  # `reason` is `{:requirement_not_met, concept_id, field}`. The errors
  # are also `{:invalid_requirement, concept_id, field, reason}` (the
  # formula failed to evaluate, or gave neither a boolean nor a number)
  # and `{:evaluation_failed, reason}`.
  @spec check(map(), Character.t(), [activation()]) ::
          :ok | {:error, term()} | {:refused, Change.t() | Character.t(), term(), term()}
  def check(%LoadedSystem{} = system, %Character{} = character, activations) do
    case requirements(system, activations) do
      [] ->
        :ok

      requirements ->
        with {:ok, resolved} <- Effects.resolved_nodes(system, character),
             do:
               requirements |> Enum.find_value(&unmet(&1, resolved)) |> outcome(system, character)
    end
  end

  defp outcome(nil, _system, _character), do: :ok

  defp outcome({:refused, reason, consequence}, system, character),
    do: refuse(system, character, reason, consequence)

  defp outcome({:error, _reason} = error, _system, _character), do: error

  defp requirements(system, activations) do
    for {concept, field} <- activations,
        requirement = ActivationRules.requirement(system.concept_metadata, concept, field),
        requirement != nil,
        do: {concept, field, requirement}
  end

  defp unmet({{_type_id, id}, field, %{requires: requires, on_refused: on_refused}}, resolved) do
    case {ResourceUsage.condition(requires, resolved), on_refused} do
      {{:ok, true}, _} -> nil
      {{:ok, false}, nil} -> {:error, {:requirement_not_met, id, field}}
      {{:ok, false}, consequence} -> {:refused, {:requirement_not_met, id, field}, consequence}
      {{:error, reason}, _} -> {:error, {:invalid_requirement, id, field, reason}}
    end
  end

  # Applies a consequence as a resource action's `applies` is applied (see
  # Characters.perform/4). One that leaves the concept's entry as it was
  # (a level added to a concept at its last, with no duration to add) is
  # reported as not applied, so a caller doesn't announce a change that
  # didn't happen.
  defp refuse(system, character, reason, {key, opts}) do
    with {:ok, application} <- AppliedConcepts.application(system, key, opts),
         changed = AppliedConcepts.put_application(system, character, application),
         false <- entry(character, application) == entry(changed, application) do
      {:refused, %Change{before: character, after: changed}, reason, :applied}
    else
      true -> {:refused, character, reason, {:not_applied, :no_change}}
      {:error, why} -> {:refused, character, reason, {:not_applied, why}}
    end
  end

  # The level and durations of the applied concept's entry, `nil` without
  # one. Durations of `nil` (saved before #259) stand for the concept's
  # default, which applying writes out, so they're read as it.
  defp entry(%Character{applied_concepts: applied}, %{key: key, default: default}) do
    case Enum.find(applied, &(AppliedConcept.key(&1) == key)) do
      nil -> nil
      %AppliedConcept{level: level, durations: durations} -> {level, durations || default}
    end
  end
end
