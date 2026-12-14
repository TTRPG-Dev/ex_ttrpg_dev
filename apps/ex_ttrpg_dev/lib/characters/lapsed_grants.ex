defmodule ExTTRPGDev.Characters.LapsedGrants do
  @moduledoc """
  Deletes the answers under concepts a character had through a grant that
  no longer holds (see "Grants" in `ExTTRPGDev.RuleSystem.Loader`): the
  granted concept's own choices, and those of the concepts its choices
  selected. Each `ExTTRPGDev.Characters` function that changes a
  character ends with `prune/2`, so a grant that holds again asks its
  choices afresh, as an applied concept does when applied again.

  Until then the answers apply only while the grant holds (see
  `ExTTRPGDev.RuleSystem.GrantRules`), so a character changed some other
  way (decisions written directly) still evaluates correctly.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The character without the answers under concepts it has only through
  grants that don't hold. A character with no such answers is returned
  as is, without evaluating it.
  """
  @spec prune(struct(), Character.t()) :: Character.t()
  def prune(%LoadedSystem{} = system, %Character{} = character) do
    grant_only = Effects.grant_only_concepts(system, character)

    if Enum.any?(character.decisions, &MapSet.member?(grant_only, &1.scope)) do
      {_effects, resolved} = Effects.resolved_state(system, character)

      lapsed =
        MapSet.difference(grant_only, Effects.granted_concepts(system, character, resolved))

      %{
        character
        | decisions: Enum.reject(character.decisions, &MapSet.member?(lapsed, &1.scope))
      }
    else
      character
    end
  end

  @doc """
  `prune/2` on the character a `ExTTRPGDev.Characters` function returns:
  `{:ok, character}`, `{:ok, character, extra}`, `{character, extra}` or
  a bare character. Anything else (an error) is returned as is.
  """
  @spec after_change(term(), struct()) :: term()
  def after_change({:ok, %Character{} = character}, system), do: {:ok, prune(system, character)}

  def after_change({:ok, %Character{} = character, extra}, system),
    do: {:ok, prune(system, character), extra}

  def after_change({%Character{} = character, extra}, system),
    do: {prune(system, character), extra}

  def after_change(%Character{} = character, system), do: prune(system, character)
  def after_change(other, _system), do: other
end
