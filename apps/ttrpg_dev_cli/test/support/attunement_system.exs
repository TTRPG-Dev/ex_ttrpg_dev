defmodule ExTTRPGDev.CLI.Test.AttunementSystem do
  @moduledoc false
  # The library's attunement fixture (test/fixtures/attunement in
  # ex_ttrpg_dev): equipment whose `attuned` field is capped at
  # max(1, Wisdom modifier).

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.Globals
  alias ExTTRPGDev.RuleSystems

  @slug "attunement_test"

  def slug, do: @slug

  def path, do: Path.expand("../../../ex_ttrpg_dev/test/fixtures/attunement", __DIR__)

  # Copies the fixture into the store as a user-defined system, so the
  # server's handlers load it by slug like any other.
  def install! do
    dir = Path.join(Globals.local_system_configs_path(), @slug)
    File.rm_rf!(dir)
    File.mkdir_p!(Path.dirname(dir))
    File.cp_r!(path(), dir)
    RuleSystems.load_system!(@slug)
  end

  # A sage with Wisdom 10, so one attunement slot, and an empty inventory.
  def sage(slug) do
    %Character{
      name: "Sage",
      generated_values: %{{"ability", "wisdom", "score"} => 10},
      decisions: [%Decision{scope: nil, choice: "background", selection: "sage"}],
      metadata: %Metadata{slug: slug, rule_system: @slug, rule_system_version: "0.0.1"}
    }
  end
end
