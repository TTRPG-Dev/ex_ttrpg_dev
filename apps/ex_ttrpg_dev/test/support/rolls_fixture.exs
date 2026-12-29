defmodule ExTTRPGDevTest.RollsFixture do
  @moduledoc false
  # Loads test/fixtures/rolls, a minimal system with rolls, and builds
  # characters for it.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/rolls", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads that copy. Returns what Loader.load/1 does.
  def load_modified(modify) do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_rolls_#{System.unique_integer([:positive])}")
    File.cp_r!(path(), dir)

    try do
      modify.(dir)
      Loader.load(dir)
    after
      File.rm_rf!(dir)
    end
  end

  # Appends `toml` to the fixture file `relative_path`, creating it if need be.
  def append(dir, relative_path, toml) do
    File.write!(Path.join(dir, relative_path), "\n" <> toml, [:append])
  end

  # An urchin with Dexterity 14 and the given fields set.
  def character(fields \\ []) do
    struct!(
      %Character{
        name: "Test",
        generated_values: %{{"ability", "dexterity", "score"} => 14},
        decisions: [%Decision{scope: nil, choice: "background", selection: "urchin"}],
        metadata: %Metadata{slug: "test", rule_system: "rolls_test", rule_system_version: "0.0.1"}
      },
      fields
    )
  end
end
