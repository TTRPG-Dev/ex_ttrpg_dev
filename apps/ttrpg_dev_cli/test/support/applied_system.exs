defmodule ExTTRPGDev.CLI.Test.AppliedSystem do
  @moduledoc false
  # The library's applied fixture (test/fixtures/applied in ex_ttrpg_dev),
  # a minimal system whose conditions can be applied to a character.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.{Graph, Loader}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  def path, do: Path.expand("../../../ex_ttrpg_dev/test/fixtures/applied", __DIR__)

  # Builds the system without the store, for tests that only serialize.
  def system! do
    data = Loader.load!(path())
    {:ok, built} = Graph.build(data)

    %LoadedSystem{
      module: data.module,
      graph: built.graph,
      nodes: built.nodes,
      rolling_methods: data.rolling_methods,
      concept_metadata: data.concept_metadata,
      effects: data.effects,
      inventory_rules: data.inventory_rules
    }
  end

  def soldier do
    %Character{
      name: "Soldier",
      generated_values: %{{"ability", "strength", "score"} => 10},
      decisions: [%Decision{scope: nil, choice: "background", selection: "soldier"}],
      metadata: %Metadata{
        slug: "applied-soldier",
        rule_system: "applied_test",
        rule_system_version: "0.0.1"
      }
    }
  end
end
