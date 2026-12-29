defmodule ExTTRPGDevTest.ResourcesFixture do
  @moduledoc false
  # Loads test/fixtures/resources, a minimal system with resources, recovery
  # events and resource actions, and builds characters for it.

  alias ExTTRPGDev.Characters.{Character, Metadata}
  alias ExTTRPGDev.RuleSystem.{Effect, Loader}
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/resources", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads that copy. Returns what Loader.load/1 does.
  def load_modified(modify) do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_resources_#{System.unique_integer([:positive])}")
    File.cp_r!(path(), dir)

    try do
      modify.(dir)
      Loader.load(dir)
    after
      File.rm_rf!(dir)
    end
  end

  defdelegate replace_in(dir, relative_path, from, to), to: ClassLevelsFixture

  # A character with the given Constitution score, character level and
  # resource usage. Max hit points are 20 at every level.
  def character(opts \\ []) do
    level = Keyword.get(opts, :level, 1)

    %Character{
      name: "Test",
      generated_values: %{
        {"ability", "constitution", "score"} => Keyword.get(opts, :constitution, 10)
      },
      effects: level_effects(level),
      resource_usage: Keyword.get(opts, :resource_usage, %{}),
      metadata: %Metadata{
        slug: "test",
        rule_system: "resources_test",
        rule_system_version: "0.0.1"
      }
    }
  end

  defp level_effects(1), do: []

  defp level_effects(level),
    do: [%Effect{target: {"character_trait", "character_level", "level"}, value: level - 1}]
end
