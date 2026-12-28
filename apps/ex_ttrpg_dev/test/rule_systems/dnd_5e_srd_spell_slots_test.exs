defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDSpellSlots do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content encodes spell slots as
  resources recovered on the rests the SRD gives them (#279). These tests
  exercise system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  @xp [0, 300, 900, 2700, 6500, 14_000, 23_000, 34_000, 48_000, 64_000] ++
        [85_000, 100_000, 120_000, 140_000, 165_000, 195_000, 225_000, 265_000] ++
        [305_000, 355_000]

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A human whose first class is `class`, every ability at 14 (enough for
  # any multiclass prerequisite). `levels` lists the class that gained
  # each level after the first.
  defp character(system, class, levels \\ []) do
    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, 14}
          ),
        decisions: [
          %Decision{scope: nil, choice: "race", selection: "human"},
          %Decision{scope: nil, choice: "class", selection: class}
        ],
        effects: [
          %Effect{
            target: {"character_trait", "experience_points", "total"},
            value: Enum.at(@xp, length(levels))
          }
        ],
        level_classes: levels
    }
  end

  defp at_level(system, class, level),
    do: character(system, class, List.duplicate(class, level - 1))

  # The slot maxes for 1st through 9th level.
  defp slots(system, character) do
    resources = resources!(system, character)
    for n <- 1..9, do: resources["spell_slots_#{n}"].max
  end

  defp current(system, character, id), do: resources!(system, character)[id].current

  defp rest(system, character, event) do
    {:ok, rested} = Characters.trigger_event(system, character, event)
    rested
  end

  describe "spell slots" do
    test "follow the class's Spellcasting table", %{system: system} do
      assert slots(system, at_level(system, "wizard", 5)) == [4, 3, 2, 0, 0, 0, 0, 0, 0]
      assert slots(system, at_level(system, "paladin", 5)) == [4, 2, 0, 0, 0, 0, 0, 0, 0]
      assert slots(system, at_level(system, "fighter", 5)) == [0, 0, 0, 0, 0, 0, 0, 0, 0]
    end

    test "a multiclassed caster's come from the Multiclass Spellcaster table",
         %{system: system} do
      # Caster level 3 + 2 = 5, though neither class alone has 3rd-level slots.
      wizard_cleric = character(system, "wizard", ["wizard", "wizard", "cleric", "cleric"])

      assert slots(system, wizard_cleric) == [4, 3, 2, 0, 0, 0, 0, 0, 0]
    end

    test "are regained on a long rest, not a short rest", %{system: system} do
      wizard = at_level(system, "wizard", 5)
      {:ok, wizard} = Characters.spend(system, wizard, "spell_slots_1", 3)
      {:ok, wizard} = Characters.spend(system, wizard, "spell_slots_3", 2)

      short = rest(system, wizard, "short_rest")
      assert current(system, short, "spell_slots_1") == 1
      assert current(system, short, "spell_slots_3") == 0

      long = rest(system, short, "long_rest")
      assert current(system, long, "spell_slots_1") == 4
      assert current(system, long, "spell_slots_3") == 2
    end
  end

  describe "Pact Magic slots" do
    test "follow the Warlock table", %{system: system} do
      for {level, count} <- [{1, 1}, {2, 2}, {11, 3}, {17, 4}] do
        assert resources!(system, at_level(system, "warlock", level))["pact_magic_slots"].max ==
                 count
      end

      assert resources!(system, at_level(system, "wizard", 5))["pact_magic_slots"].max == 0
    end

    test "are regained on a short rest", %{system: system} do
      warlock = at_level(system, "warlock", 5)
      {:ok, warlock} = Characters.spend(system, warlock, "pact_magic_slots", 2)

      assert current(system, rest(system, warlock, "short_rest"), "pact_magic_slots") == 2
    end

    test "a warlock / wizard regains only Pact Magic slots on a short rest",
         %{system: system} do
      warlock_wizard = character(system, "warlock", ["warlock", "wizard", "wizard"])

      # Pact Magic doesn't count toward the caster level: wizard 2 alone.
      assert slots(system, warlock_wizard) == [3, 0, 0, 0, 0, 0, 0, 0, 0]

      {:ok, spent} = Characters.spend(system, warlock_wizard, "pact_magic_slots", 2)
      {:ok, spent} = Characters.spend(system, spent, "spell_slots_1", 3)

      short = rest(system, spent, "short_rest")
      assert current(system, short, "pact_magic_slots") == 2
      assert current(system, short, "spell_slots_1") == 0

      assert current(system, rest(system, short, "long_rest"), "spell_slots_1") == 3
    end
  end

  describe "Eldritch Master" do
    test "regains every Pact Magic slot, once per long rest", %{system: system} do
      warlock = at_level(system, "warlock", 20)
      {:ok, warlock} = Characters.spend(system, warlock, "pact_magic_slots", 4)

      {:ok, regained, %{restored: 4}} = Characters.perform(system, warlock, "eldritch_master")
      assert current(system, regained, "pact_magic_slots") == 4

      {:ok, spent} = Characters.spend(system, regained, "pact_magic_slots", 4)

      assert Characters.perform(system, spent, "eldritch_master") ==
               {:error, {:insufficient_resource, "eldritch_master", 0}}

      {:ok, _, _} =
        Characters.perform(system, rest(system, spent, "long_rest"), "eldritch_master")
    end

    test "is a 20th-level feature", %{system: system} do
      assert resources!(system, at_level(system, "warlock", 19))["eldritch_master"].max == 0
    end
  end

  describe "Arcane Recovery" do
    # A 4th-level wizard (2 levels of slots to recover) who has spent two
    # 1st-level slots and a 2nd-level one, in a short rest.
    defp tired_wizard(system) do
      wizard = at_level(system, "wizard", 4)
      {:ok, wizard} = Characters.spend(system, wizard, "spell_slots_1", 2)
      {:ok, wizard} = Characters.spend(system, wizard, "spell_slots_2", 1)
      rest(system, wizard, "short_rest")
    end

    defp perform(system, character, action) do
      Characters.perform(system, character, action, during: "short_rest")
    end

    test "regains slots up to half the wizard level, rounded up", %{system: system} do
      {:ok, wizard, _} = perform(system, tired_wizard(system), "arcane_recovery")

      {:ok, wizard, _} = perform(system, wizard, "arcane_recovery_slot_1")
      {:ok, wizard, _} = perform(system, wizard, "arcane_recovery_slot_1")
      # Of 4: both spent slots are back.
      assert current(system, wizard, "spell_slots_1") == 4

      assert perform(system, wizard, "arcane_recovery_slot_2") ==
               {:error, {:insufficient_resource, "arcane_recovery_levels", 0}}
    end

    test "or one 2nd-level slot instead of two 1st-level ones", %{system: system} do
      {:ok, wizard, _} = perform(system, tired_wizard(system), "arcane_recovery")
      {:ok, wizard, _} = perform(system, wizard, "arcane_recovery_slot_2")

      assert current(system, wizard, "spell_slots_2") == 3

      assert perform(system, wizard, "arcane_recovery_slot_1") ==
               {:error, {:insufficient_resource, "arcane_recovery_levels", 0}}
    end

    test "is once per day: a later short rest recovers nothing until a long rest",
         %{system: system} do
      {:ok, wizard, _} = perform(system, tired_wizard(system), "arcane_recovery")
      {:ok, wizard, _} = perform(system, wizard, "arcane_recovery_slot_1")

      # Left-over budget doesn't carry into the next short rest.
      later = rest(system, wizard, "short_rest")

      assert perform(system, later, "arcane_recovery") ==
               {:error, {:insufficient_resource, "arcane_recovery", 0}}

      assert perform(system, later, "arcane_recovery_slot_1") ==
               {:error, {:insufficient_resource, "arcane_recovery_levels", 0}}

      {:ok, next_day} =
        Characters.spend(system, rest(system, later, "long_rest"), "spell_slots_1", 1)

      assert {:ok, _, _} =
               perform(system, rest(system, next_day, "short_rest"), "arcane_recovery")
    end

    test "slots are regained only after the day's use is spent", %{system: system} do
      # A new character's budget starts full, before any rest empties it.
      wizard = at_level(system, "wizard", 4)
      {:ok, wizard} = Characters.spend(system, wizard, "spell_slots_1", 1)

      assert perform(system, wizard, "arcane_recovery_slot_1") ==
               {:error, {:action_unavailable, "arcane_recovery_slot_1"}}
    end

    test "isn't used up with no slot to regain, or outside a short rest", %{system: system} do
      fresh = rest(system, at_level(system, "wizard", 4), "short_rest")

      assert perform(system, fresh, "arcane_recovery") ==
               {:error, {:action_unavailable, "arcane_recovery"}}

      assert {:error, {:not_available_during, "arcane_recovery", ["short_rest"], nil}} =
               Characters.perform(system, tired_wizard(system), "arcane_recovery")
    end

    test "is the wizard's", %{system: system} do
      assert resources!(system, at_level(system, "sorcerer", 4))["arcane_recovery"].max == 0
    end
  end

  describe "Flexible Casting" do
    defp slot(system, character, n), do: resources!(system, character)["spell_slots_#{n}"]

    test "creates a slot on top of the sorcerer's own, at the table's cost", %{system: system} do
      sorcerer = at_level(system, "sorcerer", 3)

      {:ok, sorcerer, _} = Characters.perform(system, sorcerer, "create_spell_slot_1")

      assert current(system, sorcerer, "sorcery_points") == 1
      assert %{current: 4, max: 4, temporary: 1} = slot(system, sorcerer, 1)

      # The created slot is spent first.
      {:ok, sorcerer} = Characters.spend(system, sorcerer, "spell_slots_1", 1)
      assert %{current: 4, temporary: 0} = slot(system, sorcerer, 1)
    end

    test "a created slot vanishes on a long rest", %{system: system} do
      {:ok, sorcerer, _} =
        Characters.perform(system, at_level(system, "sorcerer", 3), "create_spell_slot_1")

      assert %{current: 4, temporary: 0} = slot(system, rest(system, sorcerer, "long_rest"), 1)
      assert %{temporary: 1} = slot(system, rest(system, sorcerer, "short_rest"), 1)
    end

    test "can create a slot of a level the sorcerer has none of", %{system: system} do
      # A 6th-level sorcerer's slots stop at 3rd, and it has the 6 points a
      # 4th-level slot costs.
      sorcerer = at_level(system, "sorcerer", 6)
      {:ok, sorcerer, _} = Characters.perform(system, sorcerer, "create_spell_slot_4")

      assert %{current: 0, max: 0, temporary: 1} = slot(system, sorcerer, 4)

      {:ok, sorcerer} = Characters.spend(system, sorcerer, "spell_slots_4", 1)
      assert %{temporary: 0} = slot(system, sorcerer, 4)
    end

    test "needs the points", %{system: system} do
      assert Characters.perform(system, at_level(system, "sorcerer", 2), "create_spell_slot_2") ==
               {:error, {:insufficient_resource, "sorcery_points", 2}}
    end

    test "converts a slot into its level in sorcery points, up to the max", %{system: system} do
      sorcerer = at_level(system, "sorcerer", 5)
      {:ok, sorcerer} = Characters.spend(system, sorcerer, "sorcery_points", 4)

      {:ok, sorcerer, %{restored: 3}} =
        Characters.perform(system, sorcerer, "convert_spell_slot_3")

      assert current(system, sorcerer, "sorcery_points") == 4
      assert current(system, sorcerer, "spell_slots_3") == 1

      {:ok, sorcerer, _} = Characters.perform(system, sorcerer, "convert_spell_slot_2")
      assert current(system, sorcerer, "sorcery_points") == 5
    end

    test "converts a sorcerer / warlock's Pact Magic slot at its level", %{system: system} do
      # Sorcerer 2 (2 points), warlock 3 (two 2nd-level Pact Magic slots).
      sorcerer_warlock =
        character(system, "sorcerer", ["sorcerer", "warlock", "warlock", "warlock"])

      {:ok, spent} = Characters.spend(system, sorcerer_warlock, "sorcery_points", 2)

      {:ok, converted, %{restored: 2}} =
        Characters.perform(system, spent, "convert_pact_magic_slot")

      assert current(system, converted, "sorcery_points") == 2
      assert current(system, converted, "pact_magic_slots") == 1
    end

    test "is a sorcerer's, from 2nd level", %{system: system} do
      for character <- [at_level(system, "wizard", 5), at_level(system, "sorcerer", 1)] do
        assert Characters.perform(system, character, "convert_spell_slot_1") ==
                 {:error, {:action_unavailable, "convert_spell_slot_1"}}
      end
    end
  end
end
