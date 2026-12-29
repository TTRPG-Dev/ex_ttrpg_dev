defmodule ExTTRPGDev.CLI.Test.GrantsSystem do
  @moduledoc false
  # The library's grants fixture (test/fixtures/grants in ex_ttrpg_dev),
  # a minimal system whose classes grant features by level.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.{Effect, Graph, Loader}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  def path, do: Path.expand("../../../ex_ttrpg_dev/test/fixtures/grants", __DIR__)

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

  # A barbarian at `level` (100 XP a level).
  def barbarian(level) do
    %Character{
      name: "Barbarian",
      generated_values: %{{"ability", "strength", "score"} => 10},
      effects: [
        %Effect{
          target: {"character_trait", "experience_points", "total"},
          value: (level - 1) * 100
        }
      ],
      decisions: [%Decision{scope: nil, choice: "class", selection: "barbarian"}],
      metadata: %Metadata{
        slug: "grants-barbarian",
        rule_system: "grants_test",
        rule_system_version: "0.0.1"
      }
    }
  end
end
