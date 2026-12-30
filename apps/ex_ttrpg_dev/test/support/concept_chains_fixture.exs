defmodule ExTTRPGDevTest.ConceptChainsFixture do
  @moduledoc false
  # Loads test/fixtures/concept_chains, a minimal system of races refined
  # by subraces (and a sub-subrace) that set their own size or don't.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/concept_chains", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # A character of `race` (a root race ID), refined by each
  # `{scope_race, choice, selection}` of `refinements` in turn.
  def character(race, refinements \\ []) do
    sub_decisions =
      for {scope, choice, selection} <- refinements,
          do: %Decision{scope: {"race", scope}, choice: choice, selection: selection}

    %Character{
      name: "Test",
      generated_values: %{{"ability", "dexterity", "score"} => 10},
      decisions:
        [
          %Decision{scope: nil, choice: "race", selection: race},
          %Decision{scope: nil, choice: "background", selection: "giant_raised"}
        ] ++ sub_decisions,
      metadata: %Metadata{
        slug: "test",
        rule_system: "concept_chains_test",
        rule_system_version: "0.0.1"
      }
    }
  end
end
