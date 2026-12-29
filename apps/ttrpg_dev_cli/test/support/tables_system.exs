defmodule ExTTRPGDev.CLI.Test.TablesSystem do
  @moduledoc false
  # The library's tables fixture (test/fixtures/tables in ex_ttrpg_dev), a
  # minimal system with random tables and choices answered from them.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.Globals
  alias ExTTRPGDev.RuleSystem.{Graph, Loader}
  alias ExTTRPGDev.RuleSystems
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @slug "tables_test"

  def slug, do: @slug

  def path, do: Path.expand("../../../ex_ttrpg_dev/test/fixtures/tables", __DIR__)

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

  # Copies the fixture into the store as a user-defined system, so the
  # server's handlers load it by slug like any other.
  def install! do
    dir = Path.join(Globals.local_system_configs_path(), @slug)
    File.rm_rf!(dir)
    File.mkdir_p!(Path.dirname(dir))
    File.cp_r!(path(), dir)
    RuleSystems.load_system!(@slug)
  end

  def acolyte(decisions \\ [], slug \\ "tables-acolyte") do
    %Character{
      name: "Acolyte",
      generated_values: %{{"ability", "strength", "score"} => 10},
      decisions: [%Decision{scope: nil, choice: "background", selection: "acolyte"} | decisions],
      metadata: %Metadata{slug: slug, rule_system: @slug, rule_system_version: "0.0.1"}
    }
  end

  # A character with no background: built before the system made it a
  # building choice, or by a client that skipped it.
  def without_background(slug \\ "tables-no-background") do
    %Character{acolyte([], slug) | decisions: []}
  end
end
