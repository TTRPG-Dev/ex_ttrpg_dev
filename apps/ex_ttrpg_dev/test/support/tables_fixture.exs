defmodule ExTTRPGDevTest.TablesFixture do
  @moduledoc false
  # Loads test/fixtures/tables, a minimal system with random tables.

  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/tables", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads that copy. Returns what Loader.load/1 does.
  def load_modified(modify) do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_tables_#{System.unique_integer([:positive])}")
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
