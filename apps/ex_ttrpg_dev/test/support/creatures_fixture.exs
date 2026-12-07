defmodule ExTTRPGDevTest.CreaturesFixture do
  @moduledoc false
  # Loads test/fixtures/creatures, a minimal system with creatures
  # instantiated from fixed values.

  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/creatures", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads that copy. Returns what Loader.load/1 does.
  def load_modified(modify) do
    dir =
      Path.join(System.tmp_dir!(), "ex_ttrpg_creatures_#{System.unique_integer([:positive])}")

    File.cp_r!(path(), dir)

    try do
      modify.(dir)
      Loader.load(dir)
    after
      File.rm_rf!(dir)
    end
  end

  defdelegate replace_in(dir, relative_path, from, to), to: ClassLevelsFixture
end
