defmodule ExTTRPGDev.CLI.Test.ActivationSystem do
  @moduledoc false
  # The library's activation fixture (test/fixtures/activation in
  # ex_ttrpg_dev): Naveket, which only a neutral character may equip or
  # attune, and which gives anyone else who tries to attune it a level of
  # exhaustion (#285).

  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.Globals
  alias ExTTRPGDev.RuleSystems

  @slug "activation_test"

  def slug, do: @slug

  def path, do: Path.expand("../../../ex_ttrpg_dev/test/fixtures/activation", __DIR__)

  # Copies the fixture into the store as a user-defined system, so the
  # server's handlers load it by slug like any other.
  def install! do
    dir = Path.join(Globals.local_system_configs_path(), @slug)
    File.rm_rf!(dir)
    File.mkdir_p!(Path.dirname(dir))
    File.cp_r!(path(), dir)
    RuleSystems.load_system!(@slug)
  end

  # An acolyte of `alignment` with Strength 10 and an empty inventory.
  def acolyte(slug, alignment) do
    %Character{
      name: "Acolyte",
      generated_values: %{{"ability", "strength", "score"} => 10},
      decisions: [
        %Decision{scope: nil, choice: "background", selection: "acolyte"},
        %Decision{scope: nil, choice: "alignment", selection: alignment}
      ],
      metadata: %Metadata{slug: slug, rule_system: @slug, rule_system_version: "0.0.1"}
    }
  end
end
