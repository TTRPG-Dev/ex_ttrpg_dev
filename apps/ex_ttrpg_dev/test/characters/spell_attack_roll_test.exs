defmodule ExTTRPGDevTest.Characters.SpellAttackRoll do
  # A spell attack reads its bonus from the source of the held spell
  # (`bonus_from = "source"`, #222).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.RuleSystem.RollRules
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A wizard who took a bard level, Charisma 16 and Intelligence 13, holding
  # `spell` once per source in `sources`.
  defp character(system, spell, sources) do
    decisions = [
      %Decision{scope: nil, choice: "class", selection: "wizard"},
      %Decision{scope: nil, choice: "race", selection: "human"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    scores =
      Map.new(character.generated_values, fn
        {{"ability", "charisma", _} = key, _} -> {key, 16}
        {{"ability", "intelligence", _} = key, _} -> {key, 13}
        {key, _} -> {key, 13}
      end)

    {:ok, character} =
      Characters.level_up(system, %{character | generated_values: scores}, class: "bard")

    items =
      for source <- sources do
        {:ok, item} = InventoryItem.new("spell", spell, system.inventory_rules)
        %{item | source: source}
      end

    %{character | inventory: character.inventory ++ items}
  end

  defp bonus(system, character, field_of) do
    {_effects, resolved} = Characters.resolved_state!(system, character)
    resolved[field_of]
  end

  test "uses the spell attack bonus of the class the spell was learned through", %{system: system} do
    character = character(system, "charm_person", [{"class", "bard"}])
    result = Characters.roll!(system, character, "spell_attack", "charm_person")

    assert result.source == {"class", "bard"}
    assert result.bonus == bonus(system, character, {"class", "bard", "spell_attack_bonus"})
    refute result.bonus == bonus(system, character, {"class", "wizard", "spell_attack_bonus"})
  end

  test "a high elf's cantrip uses the high elf's Intelligence bonus", %{system: system} do
    decisions = [
      %Decision{scope: nil, choice: "class", selection: "fighter"},
      %Decision{scope: nil, choice: "race", selection: "elf"},
      %Decision{scope: {"race", "elf"}, choice: "subrace", selection: "high_elf"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    {:ok, character, []} =
      Characters.resolve_choice(system, character, {"race", "high_elf"}, "cantrip", "light")

    result = Characters.roll!(system, character, "spell_attack", "light")

    assert result.source == {"race", "high_elf"}
    assert result.bonus == bonus(system, character, {"race", "high_elf", "spell_attack_bonus"})
  end

  test "a spell held from two sources names which with source:", %{system: system} do
    character = character(system, "charm_person", [{"class", "bard"}, {"class", "wizard"}])

    assert_raise RuntimeError,
                 ~r/holds one from each of bard, wizard: name one with source:/,
                 fn ->
                   Characters.roll!(system, character, "spell_attack", "charm_person")
                 end

    result = Characters.roll!(system, character, "spell_attack", "charm_person", source: "wizard")
    assert result.source == {"class", "wizard"}
    assert result.bonus == bonus(system, character, {"class", "wizard", "spell_attack_bonus"})

    assert_raise RuntimeError, ~r/holds none from "cleric"/, fn ->
      Characters.roll!(system, character, "spell_attack", "charm_person", source: "cleric")
    end
  end

  test "a spell without a source can't be rolled this way", %{system: system} do
    character = character(system, "charm_person", [nil])

    assert_raise RuntimeError, ~r/holds none with a source/, fn ->
      Characters.roll!(system, character, "spell_attack", "charm_person")
    end
  end

  test "source: is refused for a roll that reads no source", %{system: system} do
    character = character(system, "charm_person", [{"class", "bard"}])

    assert_raise ArgumentError, ~r/doesn't read its bonus from a source/, fn ->
      Characters.roll!(system, character, "skill_check", "arcana", source: "bard")
    end
  end

  describe "the load" do
    defp validate(roll) do
      RollRules.validate(
        %{
          {"roll", "spell_attack"} => roll,
          {"spell", "light"} => %{},
          {"skill", "arcana"} => %{}
        },
        %{},
        %{"spell" => ["prepared"]}
      )
    end

    @roll %{
      "dice" => "1d20",
      "target_type" => "spell",
      "bonus_field" => "spell_attack_bonus",
      "bonus_from" => "source"
    }

    test "accepts a source bonus on an inventory type" do
      assert :ok = validate(@roll)
    end

    for {label, change, says} <- [
          {"another value", %{"bonus_from" => "target"}, ~s|bonus_from must be "source"|},
          {"no bonus_field", %{"bonus_field" => nil}, "bonus_from needs a bonus_field"},
          {"a target type that isn't an inventory type", %{"target_type" => "skill"},
           "needs an inventory type as its target_type"}
        ] do
      test "refuses #{label}" do
        roll =
          @roll
          |> Map.merge(unquote(Macro.escape(change)))
          |> Map.reject(fn {_key, value} -> is_nil(value) end)

        assert {:error, {:invalid_roll, message}} = validate(roll)
        assert message =~ unquote(says)
      end
    end
  end
end
