defmodule ExTTRPGDevTest.DeathSavesFixture do
  @moduledoc false
  # Loads test/fixtures/death_saves, a minimal system that wires dropping
  # to 0 hit points, death saves and massive damage through resource
  # hooks, and builds characters for it.

  alias ExTTRPGDev.Characters.{Character, Metadata}
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/death_saves", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Loads a copy of the fixture with `from` replaced by `to` in
  # `relative_path` (or each `{from, to}` of a list, in order). Returns
  # what Loader.load/1 does.
  def load_with(relative_path, from, to), do: load_with(relative_path, [{from, to}])

  def load_with(relative_path, replacements),
    do: load_with_files(relative_path, replacements, %{})

  # load_with/2, with each of `files` (relative path => contents) written
  # too.
  def load_with_files(relative_path, replacements, files) do
    dir =
      Path.join(System.tmp_dir!(), "ex_ttrpg_death_saves_#{System.unique_integer([:positive])}")

    File.cp_r!(path(), dir)

    try do
      for {from, to} <- replacements,
          do: ClassLevelsFixture.replace_in(dir, relative_path, from, to)

      for {file, contents} <- files do
        File.mkdir_p!(Path.dirname(Path.join(dir, file)))
        File.write!(Path.join(dir, file), contents)
      end

      Loader.load(dir)
    after
      File.rm_rf!(dir)
    end
  end

  def system_with(relative_path, from, to), do: system_with(relative_path, [{from, to}])

  def system_with(relative_path, replacements) do
    {:ok, data} = load_with(relative_path, replacements)
    ClassLevelsFixture.build_system!(data)
  end

  # A character with 67 max hit points and the given fields set.
  def character(fields \\ []) do
    struct!(
      %Character{
        name: "Test",
        generated_values: %{{"ability", "constitution", "score"} => 10},
        metadata: %Metadata{
          slug: "test",
          rule_system: "death_saves_test",
          rule_system_version: "0.0.1"
        }
      },
      fields
    )
  end
end
