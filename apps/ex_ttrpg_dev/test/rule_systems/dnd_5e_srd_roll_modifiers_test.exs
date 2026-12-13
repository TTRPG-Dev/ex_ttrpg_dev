defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDRollModifiers do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content declares the roll modifiers
  the SRD states (#213). These tests exercise system *content*, not library
  mechanics: which modifiers are in effect, applied or situational.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A character with every ability at 10, the given decisions, inventory,
  # effects and enough XP for `level`.
  defp character(system, opts) do
    xp =
      Map.fetch!(
        %{1 => 0, 2 => 300, 3 => 900, 10 => 64_000, 11 => 85_000, 15 => 165_000},
        opts[:level] || 1
      )

    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, 10}
          ),
        decisions: Keyword.get(opts, :decisions, []),
        inventory: Keyword.get(opts, :inventory, []),
        effects: [
          %Effect{target: {"character_trait", "experience_points", "total"}, value: xp}
          | Keyword.get(opts, :effects, [])
        ],
        level_classes: []
    }
  end

  defp root(type, id), do: %Decision{scope: nil, choice: type, selection: id}
  defp sub(scope, choice, id), do: %Decision{scope: scope, choice: choice, selection: id}

  defp roll(system, opts, roll_id, concept_id),
    do: Characters.roll!(system, character(system, opts), roll_id, concept_id)

  defp kinds(modifiers), do: Enum.map(modifiers, &{&1.kind, &1.value})
  defp situations(result), do: Enum.map(result.situational, &{&1.kind, &1.situation})

  test "a weapon attack is a critical on a natural 20 only", %{system: system} do
    results = for _ <- 1..60, do: roll(system, [], "weapon_attack", "dagger")

    assert Enum.all?(results, &(&1.critical == hd(&1.rolls) >= 20))

    assert Enum.all?(
             for(_ <- 1..5, do: roll(system, [], "skill_check", "stealth")),
             &(&1.critical == nil)
           )
  end

  describe "races" do
    test "Halfling Lucky rerolls 1s on attacks, checks and saves; Brave is situational", %{
      system: system
    } do
      opts = [
        decisions: [
          root("race", "halfling"),
          sub({"race", "halfling"}, "subrace", "lightfoot_halfling")
        ]
      ]

      for {roll_id, concept} <- [
            {"weapon_attack", "dagger"},
            {"skill_check", "stealth"},
            {"saving_throw", "wisdom"}
          ] do
        assert kinds(roll(system, opts, roll_id, concept).modifiers) == [{"reroll_below", 2}]
      end

      assert situations(roll(system, opts, "saving_throw", "wisdom")) ==
               [{"advantage", "against being frightened"}]
    end

    test "Dwarven Resilience, Fey Ancestry and Gnome Cunning are situational advantage on saves",
         %{system: system} do
      for {race, subrace, save, situation} <- [
            {"dwarf", "hill_dwarf", "constitution", "against poison"},
            {"elf", "high_elf", "dexterity", "against being charmed"},
            {"gnome", "rock_gnome", "wisdom", "against magic"}
          ] do
        opts = [decisions: [root("race", race), sub({"race", race}, "subrace", subrace)]]
        result = roll(system, opts, "saving_throw", save)

        assert %{mode: :normal, modifiers: []} = result
        assert situations(result) == [{"advantage", situation}]
      end
    end

    test "Gnome Cunning covers only Intelligence, Wisdom and Charisma saves", %{system: system} do
      opts = [decisions: [root("race", "gnome"), sub({"race", "gnome"}, "subrace", "rock_gnome")]]

      assert roll(system, opts, "saving_throw", "strength").situational == []
      assert [_] = roll(system, opts, "saving_throw", "charisma").situational
    end
  end

  describe "classes" do
    test "Barbarian Danger Sense and Reckless Attack from 2nd level", %{system: system} do
      at = &[decisions: [root("class", "barbarian")], level: &1]

      assert roll(system, at.(1), "saving_throw", "dexterity").situational == []
      assert roll(system, at.(1), "weapon_attack", "greataxe").situational == []

      assert [{"advantage", danger_sense}] =
               situations(roll(system, at.(2), "saving_throw", "dexterity"))

      assert danger_sense =~ "against effects you can see"
      assert roll(system, at.(2), "saving_throw", "wisdom").situational == []

      assert [{"advantage", reckless}] =
               situations(roll(system, at.(2), "weapon_attack", "greataxe"))

      assert reckless =~ "attack recklessly"
    end

    test "Rogue Reliable Talent from 11th level on proficient skill checks", %{system: system} do
      proficient = %Effect{target: {"skill", "stealth", "proficiency"}, value: 1}
      at = &[decisions: [root("class", "rogue")], level: &1, effects: [proficient]]

      assert roll(system, at.(10), "skill_check", "stealth").modifiers == []

      result = roll(system, at.(11), "skill_check", "stealth")
      assert kinds(result.modifiers) == [{"minimum_die", 10}]
      assert hd(result.rolls) >= 10

      assert roll(system, at.(11), "skill_check", "arcana").modifiers == []
    end

    test "Champion Improved Critical at 3rd level and Superior Critical at 15th", %{
      system: system
    } do
      at = fn level ->
        [
          decisions: [root("class", "fighter"), sub({"class", "fighter"}, "subclass", "champion")],
          level: level
        ]
      end

      assert roll(system, at.(2), "weapon_attack", "longsword").modifiers == []

      assert kinds(roll(system, at.(3), "weapon_attack", "longsword").modifiers) == [
               {"crit_range", 19}
             ]

      results = for _ <- 1..60, do: roll(system, at.(15), "weapon_attack", "longsword")
      assert Enum.all?(results, &(&1.critical == hd(&1.rolls) >= 18))
    end
  end

  describe "armor" do
    test "armor with a Stealth disadvantage gives it on Stealth checks while worn", %{
      system: system
    } do
      wearing = fn id, equipped ->
        [
          inventory: [
            %InventoryItem{
              concept_type: "equipment",
              concept_id: id,
              fields: %{"equipped" => equipped}
            }
          ]
        ]
      end

      assert %{mode: :disadvantage} =
               roll(system, wearing.("chain_mail", true), "skill_check", "stealth")

      assert %{mode: :normal} =
               roll(system, wearing.("chain_mail", false), "skill_check", "stealth")

      assert %{mode: :normal} =
               roll(system, wearing.("chain_mail", true), "skill_check", "athletics")

      assert %{mode: :normal} =
               roll(system, wearing.("leather_armor", true), "skill_check", "stealth")
    end
  end
end
