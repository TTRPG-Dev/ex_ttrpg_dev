defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDSpellEffects do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content encodes the states spells
  put a creature in (#300): which rolls they change and how long they
  last. These tests exercise system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A level 1 human fighter with every ability at 13.
  defp fighter(system) do
    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, 13}
          ),
        decisions: [
          %Decision{scope: nil, choice: "race", selection: "human"},
          %Decision{scope: nil, choice: "class", selection: "fighter"}
        ],
        effects: [],
        level_classes: []
    }
  end

  defp blessed(system) do
    {:ok, blessed} = Characters.apply_concept(system, fighter(system), "condition", "blessed")
    blessed
  end

  describe "blessed" do
    test "adds a d4 to attack rolls and saving throws", %{system: system} do
      for {roll_id, concept_id} <- [{"weapon_attack", "dagger"}, {"saving_throw", "wisdom"}] do
        result = Characters.roll!(system, blessed(system), roll_id, concept_id)

        assert %{extra_dice: [%{dice: "1d4", rolls: [d4], source: {"condition", "blessed"}}]} =
                 result

        assert result.total == Enum.sum(result.rolls) + result.bonus + d4
      end
    end

    test "leaves ability checks alone", %{system: system} do
      assert %{extra_dice: []} =
               Characters.roll!(system, blessed(system), "skill_check", "stealth")
    end

    test "adds the d4 to a death saving throw", %{system: system} do
      {:ok, down, _} =
        Characters.spend(system, blessed(system), "hit_points", 12, overflow: :clamp)

      assert {:ok, _down, %{total: total, roll: roll, roll_result: %{extra_dice: [%{total: d4}]}}} =
               Characters.perform(system, down, "death_save")

      assert total == roll + d4
    end

    test "lasts 1 minute", %{system: system} do
      {:ok, later} = Characters.pass_time(system, blessed(system), 9, "round")
      assert Enum.map(later.applied_concepts, & &1.id) == ["blessed"]

      {:ok, later} = Characters.pass_time(system, later, 1, "round")
      assert later.applied_concepts == []
    end
  end
end
