defmodule ExTTRPGDevTest.ActivationFixture do
  @moduledoc false
  # Loads test/fixtures/activation, a minimal system with activation
  # prerequisites (Naveket, #285), and builds characters for it.

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.{Graph, Loader}
  alias ExTTRPGDevTest.ClassLevelsFixture

  def path, do: Path.expand("../fixtures/activation", __DIR__)

  def system!, do: ClassLevelsFixture.build_system!(Loader.load!(path()))

  # Copies the fixture to a temp dir, lets `modify` change its files, and
  # loads and builds that copy: `:ok`, or the load's or the graph's error.
  def load_modified(modify) do
    dir =
      Path.join(System.tmp_dir!(), "ex_ttrpg_activation_#{System.unique_integer([:positive])}")

    File.cp_r!(path(), dir)

    try do
      modify.(dir)

      with {:ok, data} <- Loader.load(dir),
           {:ok, _built} <- Graph.build(data),
           do: :ok
    after
      File.rm_rf!(dir)
    end
  end

  defdelegate replace_in(dir, relative_path, from, to), to: ClassLevelsFixture

  def append_core(dir, toml),
    do: File.write!(Path.join(dir, "concepts/core.toml"), "\n" <> toml, [:append])

  # An acolyte of the given alignment, with Strength 10.
  def character(alignment, fields \\ []) do
    struct!(
      %Character{
        name: "Test",
        generated_values: %{{"ability", "strength", "score"} => 10},
        decisions: [
          %Decision{scope: nil, choice: "background", selection: "acolyte"},
          %Decision{scope: nil, choice: "alignment", selection: alignment}
        ],
        metadata: %Metadata{
          slug: "test",
          rule_system: "activation_test",
          rule_system_version: "0.0.1"
        }
      },
      fields
    )
  end
end
