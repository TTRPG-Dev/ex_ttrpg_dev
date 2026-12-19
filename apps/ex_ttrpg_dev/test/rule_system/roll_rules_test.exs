defmodule ExTTRPGDev.RuleSystem.RollRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, RollRules}
  alias ExTTRPGDevTest.RollsFixture

  doctest RollRules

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

  describe "target_type" do
    test "is required" do
      assert {:error, {:invalid_roll, message}} =
               build(add_roll(~s|[roll.extra]\ndice = "1d20"|))

      assert message =~ ~s|roll "extra" needs a target_type|
    end

    test "must be a concept type the system has concepts of" do
      for type <- [~s|"spell"|, "3"] do
        assert {:error, {:invalid_roll, message}} =
                 build(add_roll(~s|[roll.extra]\ntarget_type = #{type}\ndice = "1d20"|))

        assert message =~
                 ~s|roll "extra" target_type must be a concept type the system has concepts of, got: #{type}|
      end
    end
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

  describe "roll_modifiers" do
    # A background declaring one modifier entry, given as inline TOML.
    defp with_modifier(entry) do
      &RollsFixture.append(&1, "concepts/core.toml", """
      [background.acrobat]
      name = "Acrobat"
      roll_modifiers = [#{entry}]
      """)
    end

    test "valid entries build, and the reader lists those affecting a roll and target" do
      entries = [
        ~s|{roll = "check", kind = "advantage", target = "stealth"}|,
        ~s|{roll = ["check", "attack"], kind = "reroll_below", value = 2}|,
        ~s|{roll = "*", kind = "crit_range", value = 19, when = "ability('dexterity').score >= 10"}|,
        ~s|{roll = "check", kind = "minimum_die", value = 10, target_when = "skill(target).proficiency >= 1"}|,
        ~s|{roll = "*", kind = "disadvantage", situation = "in the dark"}|,
        ~s|{roll = "check", kind = "bonus_dice", value = "1d4"}|,
        ~s|{roll = "check", kind = "penalty_dice", value = "1d4+1d6"}|
      ]

      {:ok, data} = RollsFixture.load_modified(with_modifier(Enum.join(entries, ", ")))
      assert {:ok, _} = Graph.build(data)

      kinds = fn roll, target ->
        data.concept_metadata
        |> RollRules.modifiers({"background", "acrobat"}, roll, target)
        |> Enum.map(& &1.kind)
      end

      assert kinds.("check", "stealth") ==
               ~w(advantage reroll_below minimum_die disadvantage bonus_dice penalty_dice)

      assert kinds.("check", "climbing") ==
               ~w(reroll_below minimum_die disadvantage bonus_dice penalty_dice)

      assert kinds.("attack", "dagger") == ~w(reroll_below crit_range disadvantage)
      # "*" lowers the crit range only of rolls that have one.
      assert kinds.("damage", "dagger") == ~w(disadvantage)

      assert [
               %{
                 source: {"background", "acrobat"},
                 value: 2,
                 targets: nil,
                 rolls: ["check", "attack"]
               }
             ] =
               data.concept_metadata
               |> RollRules.modifiers({"background", "acrobat"}, "attack", "dagger")
               |> Enum.filter(&(&1.kind == "reroll_below"))
    end

    test "mistakes fail the build" do
      for {entry, expected} <- [
            {~s|{roll = "check", kind = "lucky"}|, ~s|"kind" must be one of|},
            {~s|{roll = "check"}|, ~s|"kind" must be one of|},
            {~s|{kind = "advantage"}|, ~s|"roll" must be a roll ID|},
            {~s|{roll = "save", kind = "advantage"}|, ~s|names roll "save", which the system|},
            {~s|{roll = ["check", 1], kind = "advantage"}|, ~s|must list roll IDs|},
            {~s|{roll = "check", kind = "advantage", value = 1}|, ~s|takes no "value"|},
            {~s|{roll = "check", kind = "reroll_below"}|, "needs a whole number"},
            {~s|{roll = "check", kind = "minimum_die", value = 0}|, "of at least 1, got: 0"},
            {~s|{roll = "check", kind = "minimum_die", value = 1.5}|, "got: 1.5"},
            {~s|{roll = "check", kind = "minimum_die", value = "1d4"}|, "needs a whole number"},
            {~s|{roll = "check", kind = "bonus_dice"}|, ~s|needs dice notation as its "value"|},
            {~s|{roll = "check", kind = "bonus_dice", value = 4}|, "got: 4"},
            {~s|{roll = "check", kind = "penalty_dice", value = "-1d4"}|, ~s|got: "-1d4"|},
            {~s|{roll = "check", kind = "bonus_dice", value = "2"}|, ~s|got: "2"|},
            {~s|{roll = "check", kind = "bonus_dice", value = "0d4"}|,
             "must roll at least one of each die"},
            {~s|{roll = "damage", kind = "crit_range", value = 19}|,
             ~s|crit range of roll "damage", which has no crit_range|},
            {~s|{roll = "check", kind = "advantage", target = "dagger"}|,
             ~s|names target "dagger", which isn't a skill concept|},
            {~s|{roll = ["attack", "check"], kind = "advantage", target = "dagger"}|,
             "isn't a skill concept"},
            {~s|{roll = "*", kind = "advantage", target = "stealth"}|, ~s|("*") can't|},
            {~s|{roll = "check", kind = "advantage", target = []}|, ~s|"target" must be|},
            {~s|{roll = "check", kind = "advantage", situation = 3}|,
             ~s|"situation" must be text|},
            {~s|{roll = "check", kind = "advantage", when = "ability('wisdom').score > 1"}|,
             ~s|"when" reads ability('wisdom').score, which isn't a node|},
            {~s|{roll = "check", kind = "advantage", when = "1 +"}|,
             ~s|"when" "1 +" doesn't parse|},
            {~s|{roll = "check", kind = "advantage", when = true}|, "must be a formula string"},
            {~s|{roll = "*", kind = "advantage", target_when = "skill(target).proficiency >= 1"}|,
             ~s|reads skill('dagger').proficiency, which isn't a node for target "dagger"|},
            {~s|{roll = "check", kind = "advantage", if = "1"}|, ~s|unknown keys ["if"]|},
            {~s|{roll = "check", kind = "advantage", when = "item.equipped"}|,
             "reads item.equipped, but background isn't an inventory type"},
            {~s|{roll = "check", kind = "advantage", target_when = "item.equipped"}|,
             "isn't an inventory type"},
            {~s|"advantage"|, "must be a table"}
          ] do
        assert {:error, {:invalid_roll_modifier, message}} = build(with_modifier(entry))
        assert message =~ "background('acrobat').roll_modifiers entry 1"
        assert message =~ expected
      end
    end

    test "must be a list" do
      modify =
        &RollsFixture.append(&1, "concepts/core.toml", """
        [background.acrobat.roll_modifiers]
        roll = "check"
        kind = "advantage"
        """)

      assert {:error, {:invalid_roll_modifier, message}} = build(modify)
      assert message =~ "background('acrobat').roll_modifiers must be a list of tables"
    end
  end

  describe "roll_modifiers on inventory items" do
    defp with_dagger_modifier(entry) do
      &ExTTRPGDevTest.ClassLevelsFixture.replace_in(
        &1,
        "concepts/core.toml",
        ~s|[weapon.dagger]\nname = "Dagger"\n|,
        ~s|[weapon.dagger]\nname = "Dagger"\nroll_modifiers = [#{entry}]\n|
      )
    end

    test "may read a field of the item type's schema" do
      assert {:ok, _} =
               build(
                 with_dagger_modifier(
                   ~s|{roll = "attack", kind = "advantage", when = "item.equipped"}|
                 )
               )
    end

    test "may not read a field the schema doesn't have" do
      assert {:error, {:invalid_roll_modifier, message}} =
               build(
                 with_dagger_modifier(
                   ~s|{roll = "attack", kind = "advantage", when = "item.attuned"}|
                 )
               )

      assert message =~ "weapon('dagger').roll_modifiers entry 1"
      assert message =~ "reads item.attuned, which isn't a field of weapon items"
    end
  end
end
