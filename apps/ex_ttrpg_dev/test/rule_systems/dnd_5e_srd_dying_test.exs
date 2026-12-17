defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDDying do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content encodes the SRD's rules for
  dropping to 0 hit points (#243): falling unconscious, instant death and
  death saving throws. These tests exercise system *content*, not library
  mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A level 1 human fighter with every ability at 13 (14 with the human's
  # +1): 12 maximum hit points.
  defp fighter(system), do: adventurer(system, "human", "fighter")

  # A `race` `class` with every ability at 13, at level 1 or 6.
  defp adventurer(system, race, class, level \\ 1) do
    xp = %{1 => 0, 6 => 14_000}

    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, 13}
          ),
        decisions: [
          %Decision{scope: nil, choice: "race", selection: race},
          %Decision{scope: nil, choice: "class", selection: class}
        ],
        effects: [
          %Effect{
            target: {"character_trait", "experience_points", "total"},
            value: Map.fetch!(xp, level)
          }
        ],
        level_classes: List.duplicate(class, level - 1)
    }
  end

  defp current(system, character, id),
    do: resources!(system, character)[id].current

  defp conditions(character), do: character.applied_concepts |> Enum.map(& &1.id) |> Enum.sort()

  defp damage(system, character, amount),
    do: Characters.spend(system, character, "hit_points", amount, overflow: :clamp)

  test "the fighter has 12 hit points", %{system: system} do
    assert current(system, fighter(system), "hit_points") == 12
  end

  describe "dropping to 0 hit points" do
    # Instant death needs damage left over; a maximum cut to 0 deals none.
    test "a maximum halved to 0 knocks out but doesn't kill", %{system: system} do
      frail = fighter(system)

      frail = %{
        frail
        | effects: [
            %Effect{target: {"character_trait", "max_hit_points", "points"}, value: -11}
            | frail.effects
          ]
      }

      assert current(system, frail, "hit_points") == 1

      {:ok, exhausted} =
        Characters.apply_concept(system, frail, "condition", "exhaustion", level: 4)

      assert current(system, exhausted, "hit_points") == 0
      assert conditions(exhausted) == ["exhaustion", "unconscious"]
    end

    test "damage that leaves the character at 0 knocks them unconscious", %{system: system} do
      {:ok, down, %{overflow: 3}} = damage(system, fighter(system), 15)

      assert current(system, down, "hit_points") == 0
      assert conditions(down) == ["unconscious"]
    end

    test "damage left over equal to the maximum kills outright", %{system: system} do
      # The SRD's example: 6 of 12 hit points, 18 damage, 12 left over
      {:ok, hurt, _} = damage(system, fighter(system), 6)
      {:ok, down, %{overflow: 12}} = damage(system, hurt, 18)

      assert conditions(down) == ["dead", "unconscious"]
    end

    test "damage left over below the maximum doesn't", %{system: system} do
      {:ok, down, %{overflow: 11}} = damage(system, fighter(system), 23)
      refute "dead" in conditions(down)
    end

    test "damage without the overflow option is refused past 0", %{system: system} do
      assert Characters.spend(system, fighter(system), "hit_points", 13) ==
               {:error, {:insufficient_resource, "hit_points", 12}}
    end

    test "regaining any hit points ends the unconsciousness", %{system: system} do
      {:ok, down, _} = damage(system, fighter(system), 12)
      {:ok, healed} = Characters.restore(system, down, "hit_points", 1)

      assert conditions(healed) == []
    end
  end

  describe "death saving throws" do
    defp dying(system) do
      {:ok, down, _} = damage(system, fighter(system), 12)
      down
    end

    defp tallies(system, character) do
      resources = resources!(system, character)
      {resources["death_save_successes"].current, resources["death_save_failures"].current}
    end

    test "each roll matches the SRD's outcome", %{system: system} do
      for _ <- 1..60 do
        {:ok, after_roll, %{roll: roll, total: total}} =
          Characters.perform(system, dying(system), "death_save")

        cond do
          roll == 20 ->
            assert current(system, after_roll, "hit_points") == 1
            assert conditions(after_roll) == []

          roll == 1 ->
            assert tallies(system, after_roll) == {3, 1}

          total >= 10 ->
            assert tallies(system, after_roll) == {2, 3}

          true ->
            assert tallies(system, after_roll) == {3, 2}
        end
      end
    end

    test "three successes make the character stable and reset both tallies", %{
      system: system
    } do
      {:ok, failing} = Characters.spend(system, dying(system), "death_save_failures", 2)
      {:ok, stable} = Characters.spend(system, failing, "death_save_successes", 3)

      assert conditions(stable) == ["stable", "unconscious"]
      assert tallies(system, stable) == {3, 3}
    end

    test "stabilizing by spending the successes left resets the failures", %{system: system} do
      # A Medicine check on a creature with one success and two failures.
      {:ok, dying} = Characters.spend(system, dying(system), "death_save_failures", 2)
      {:ok, dying} = Characters.spend(system, dying, "death_save_successes", 1)

      {:ok, stable, %{overflow: 1}} =
        Characters.spend(system, dying, "death_save_successes", 3, overflow: :clamp)

      assert conditions(stable) == ["stable", "unconscious"]
      assert tallies(system, stable) == {3, 3}
    end

    test "three failures kill", %{system: system} do
      {:ok, dead} = Characters.spend(system, dying(system), "death_save_failures", 3)
      assert "dead" in conditions(dead)
    end

    test "only a dying character rolls: not at full health, stable or dead", %{
      system: system
    } do
      unavailable = {:error, {:action_unavailable, "death_save"}}

      assert Characters.perform(system, fighter(system), "death_save") == unavailable

      {:ok, stable} = Characters.spend(system, dying(system), "death_save_successes", 3)
      assert Characters.perform(system, stable, "death_save") == unavailable

      {:ok, dead} = Characters.spend(system, dying(system), "death_save_failures", 3)
      assert Characters.perform(system, dead, "death_save") == unavailable
    end

    test "healing resets the tallies and ends unconscious and stable", %{system: system} do
      {:ok, failing} = Characters.spend(system, dying(system), "death_save_failures", 2)
      {:ok, healed} = Characters.restore(system, failing, "hit_points", 3)

      assert conditions(healed) == []
      assert tallies(system, healed) == {3, 3}

      {:ok, stable} = Characters.spend(system, dying(system), "death_save_successes", 3)
      {:ok, healed} = Characters.restore(system, stable, "hit_points", 1)
      assert conditions(healed) == []
    end
  end

  describe "a death saving throw is a saving throw" do
    defp death_save(system, character) do
      {:ok, _character, %{roll_result: result}} =
        Characters.perform(system, character, "death_save")

      result
    end

    defp modifier_sources(result), do: Enum.map(result.modifiers, & &1.source)

    # Dropped to exactly 0: unconscious, not killed outright.
    defp down(system, character) do
      {:ok, down, %{overflow: 0}} =
        damage(system, character, current(system, character, "hit_points"))

      down
    end

    test "it's the saving throw roll, with no ability behind it", %{system: system} do
      result = death_save(system, dying(system))

      assert %{roll_id: "saving_throw", concept_id: "death", bonus: 0, mode: :normal} = result
    end

    test "exhaustion's disadvantage on saving throws applies from level 3", %{system: system} do
      {:ok, tired} =
        Characters.apply_concept(system, dying(system), "condition", "exhaustion", level: 2)

      assert death_save(system, tired).mode == :normal

      {:ok, exhausted} =
        Characters.apply_concept(system, tired, "condition", "exhaustion", level: 3)

      assert death_save(system, exhausted).mode == :disadvantage
    end

    test "a halfling's Lucky applies", %{system: system} do
      down = down(system, adventurer(system, "halfling", "fighter"))
      assert {"race", "halfling"} in modifier_sources(death_save(system, down))
    end

    test "a modifier for named saving throws doesn't apply", %{system: system} do
      # Gnome Cunning: Intelligence, Wisdom and Charisma saving throws.
      result = death_save(system, down(system, adventurer(system, "gnome", "fighter")))

      assert result.modifiers == []
      assert result.situational == []
    end

    test "a paladin's Aura of Protection adds to it while conscious", %{system: system} do
      # Charisma 14 (13, +1 human): +2 from level 6.
      paladin = adventurer(system, "human", "paladin", 6)
      {_effects, values} = Characters.resolved_state!(system, paladin)
      assert values[{"saving_throw", "death", "modifier"}] == 2
      # Wisdom +2, proficiency +3, the aura +2.
      assert values[{"saving_throw", "wisdom", "modifier"}] == 2 + 3 + 2
    end

    test "a paladin at 0 hit points is unconscious, so its aura adds nothing", %{
      system: system
    } do
      # "You must be conscious to grant this bonus."
      down = down(system, adventurer(system, "human", "paladin", 6))
      {_effects, values} = Characters.resolved_state!(system, down)

      assert death_save(system, down).bonus == 0
      assert values[{"saving_throw", "wisdom", "modifier"}] == 2 + 3
    end
  end
end
