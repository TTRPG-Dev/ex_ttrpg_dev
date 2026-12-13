defmodule ExTTRPGDev.RuleSystem.RollRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, RollRules}
  alias ExTTRPGDevTest.RollsFixture

  defp build(modify) do
    {:ok, data} = RollsFixture.load_modified(modify)
    Graph.build(data)
  end

  defp add_roll(toml), do: &RollsFixture.append(&1, "concepts/rolls.toml", toml)

  test "the fixture builds, and only its attack has a crit range" do
    {:ok, data} = Loader.load(RollsFixture.path())
    assert {:ok, _} = Graph.build(data)

    assert RollRules.crit_range(data.concept_metadata[{"roll", "attack"}]) == 20
    assert RollRules.crit_range(data.concept_metadata[{"roll", "damage"}]) == nil
  end

  test "dnd_5e_srd builds" do
    {:ok, data} =
      Loader.load(Application.app_dir(:ex_ttrpg_dev, "priv/system_configs/dnd_5e_srd"))

    assert {:ok, _} = Graph.build(data)
  end

  describe "crit_range" do
    test "must be a face of the roll's one fixed die" do
      for {toml, expected} <- [
            {~s|dice = "1d20"\ncrit_range = 21|, "must be a whole number from 1 to 20, got: 21"},
            {~s|dice = "1d20"\ncrit_range = 0|, "must be a whole number from 1 to 20, got: 0"},
            {~s|dice = "1d20"\ncrit_range = "19"|, ~s|got: "19"|},
            {~s|dice = "2d6"\ncrit_range = 12|, ~s|to be one die, such as "1d20", got: "2d6"|},
            {~s|dice = "1d6*2"\ncrit_range = 6|, "to be one die"},
            {~s|dice_field = "attack_bonus"\ncrit_range = 20|, ~s|needs fixed "dice"|}
          ] do
        roll = "[roll.extra]\ntarget_type = \"weapon\"\n" <> toml

        assert {:error, {:invalid_roll, message}} = build(add_roll(roll))
        assert message =~ ~s|roll "extra" crit_range|
        assert message =~ expected
      end
    end

    test "may be any face, and a die with a modifier still has one natural face" do
      assert {:ok, _} =
               build(
                 add_roll(
                   ~s|[roll.extra]\ntarget_type = "weapon"\ndice = "1d20+1"\ncrit_range = 1|
                 )
               )
    end
  end
end
