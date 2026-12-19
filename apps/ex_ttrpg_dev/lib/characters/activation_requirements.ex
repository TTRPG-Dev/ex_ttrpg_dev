defmodule ExTTRPGDev.Characters.ActivationRequirements do
  @moduledoc false
  # Holds item fields becoming true to their concepts' `requires` (see
  # ExTTRPGDev.RuleSystem.ActivationRules), for every operation that sets
  # one: Characters.add_item/5, set_item_field/5 and activate/4. Each
  # passes only the fields it turns true, never ones already true or
  # turned false, which are never gated.

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.ResourceUsage
  alias ExTTRPGDev.RuleSystem.ActivationRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @type activation :: {{String.t(), String.t()}, String.t()}

  @doc false
  # Checks each `{concept, field}` in `activations` against `character`
  # as it is, in order, stopping at the first unmet. The character is
  # evaluated once, and only when one of them has a requirement. `:ok` or
  # `{:error, reason}`: `{:requirement_not_met, concept_id, field}`,
  # `{:invalid_requirement, concept_id, field, reason}` (the formula
  # failed to evaluate, or gave neither a boolean nor a number) or
  # `{:evaluation_failed, reason}`.
  @spec check(map(), Character.t(), [activation()]) :: :ok | {:error, term()}
  def check(%LoadedSystem{} = system, %Character{} = character, activations) do
    case requirements(system, activations) do
      [] ->
        :ok

      requirements ->
        with {:ok, resolved} <- Effects.resolved_nodes(system, character),
             do: Enum.find_value(requirements, :ok, &unmet(&1, resolved))
    end
  end

  defp requirements(system, activations) do
    for {concept, field} <- activations,
        requirement = ActivationRules.requirement(system.concept_metadata, concept, field),
        requirement != nil,
        do: {concept, field, requirement}
  end

  defp unmet({{_type_id, id}, field, %{requires: requires}}, resolved) do
    case ResourceUsage.condition(requires, resolved) do
      {:ok, true} -> nil
      {:ok, false} -> {:error, {:requirement_not_met, id, field}}
      {:error, reason} -> {:error, {:invalid_requirement, id, field, reason}}
    end
  end
end
