defmodule ExTTRPGDevTest.PcAvailableFixture do
  @moduledoc false
  # Loads test/fixtures/pc_available, a minimal system with races kept out
  # of player-character options (pc_available = false): a root race
  # (kobold) and a subrace (drow).

  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/pc_available", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads that copy. Returns what Loader.load/1 does.
  def load_modified(modify) do
    dir =
      Path.join(System.tmp_dir!(), "ex_ttrpg_pc_available_#{System.unique_integer([:positive])}")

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
