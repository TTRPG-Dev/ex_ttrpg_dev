defmodule ExTTRPGDevTest.AppliedFixture do
  @moduledoc false
  # Loads test/fixtures/applied, a minimal system whose conditions can be
  # applied to a character, and builds characters for it.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/applied", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads that copy. Returns what Loader.load/1 does.
  def load_modified(modify) do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_applied_#{System.unique_integer([:positive])}")
    File.cp_r!(path(), dir)

    try do
      modify.(dir)
      Loader.load(dir)
    after
      File.rm_rf!(dir)
    end
  end

  defdelegate replace_in(dir, relative_path, from, to), to: ClassLevelsFixture

  # Appends `toml` to the fixture's conditions file.
  def append_conditions(dir, toml) do
    File.write!(Path.join(dir, "concepts/conditions.toml"), "\n" <> toml, [:append])
  end

  # A soldier with Strength 10 and the given fields set.
  def character(fields \\ []) do
    struct!(
      %Character{
        name: "Test",
        generated_values: %{{"ability", "strength", "score"} => 10},
        decisions: [%Decision{scope: nil, choice: "background", selection: "soldier"}],
        metadata: %Metadata{
          slug: "test",
          rule_system: "applied_test",
          rule_system_version: "0.0.1"
        }
      },
      fields
    )
  end
end
