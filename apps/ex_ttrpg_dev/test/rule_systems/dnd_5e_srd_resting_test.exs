defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDResting do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content encodes the SRD's resting
  rules (#278): rest and turn events, hit points and Hit Dice. These tests
  exercise system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems

  @xp %{1 => 0, 2 => 300, 3 => 900, 4 => 2700, 5 => 6500}

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A human whose first class is `class` with every ability at 14 (enough
  # for any multiclass prerequisite) and `max_hp` maximum hit points.
  # `levels` lists the class that gained each level after the first.
  defp character(system, class, opts \\ []) do
    levels = Keyword.get(opts, :levels, [])

    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, Keyword.get(opts, :score, 14)}
          ),
        decisions: [
          %Decision{scope: nil, choice: "race", selection: "human"},
          %Decision{scope: nil, choice: "class", selection: class}
        ],
        effects: [
          %Effect{
            target: {"character_trait", "experience_points", "total"},
            value: Map.fetch!(@xp, length(levels) + 1)
          }
        ],
        level_classes: levels
    }
  end

  defp resource(system, character, id) do
    system |> Characters.resources(character) |> Map.fetch!(id)
  end

  defp current(system, character, id), do: resource(system, character, id).current

  describe "hit points" do
    test "the maximum is the character's max hit points", %{system: system} do
      fighter = character(system, "fighter")
      {_effects, values} = Characters.resolved_state(system, fighter)

      assert resource(system, fighter, "hit_points").max ==
               values[{"character_trait", "max_hit_points", "points"}]
    end

    test "damage takes temporary hit points first", %{system: system} do
      fighter = character(system, "fighter")
      max = current(system, fighter, "hit_points")

      {:ok, fighter} = Characters.set_temporary(system, fighter, "hit_points", 5)
      {:ok, fighter} = Characters.spend(system, fighter, "hit_points", 7)

      assert %{current: current, temporary: 0} = resource(system, fighter, "hit_points")
      assert current == max - 2
    end

    test "a long rest restores every hit point and clears temporary ones", %{system: system} do
      fighter = character(system, "fighter")
      max = current(system, fighter, "hit_points")

      {:ok, fighter} = Characters.spend(system, fighter, "hit_points", max - 1)
      {:ok, fighter} = Characters.set_temporary(system, fighter, "hit_points", 4)
      {:ok, rested} = Characters.trigger_event(system, fighter, "long_rest")

      assert %{current: ^max, temporary: 0} = resource(system, rested, "hit_points")
    end

    test "a long rest needs at least 1 hit point", %{system: system} do
      fighter = character(system, "fighter")
      max = current(system, fighter, "hit_points")
      {:ok, fighter} = Characters.spend(system, fighter, "hit_points", max)

      assert Characters.trigger_event(system, fighter, "long_rest") ==
               {:error, {:event_requirement_failed, "long_rest"}}
    end
  end

  describe "exhaustion" do
    test "level 4 halves the hit point maximum, rounded down", %{system: system} do
      # Fighter 1 with Constitution 16: 10 + 3 = 13, an odd maximum
      fighter = character(system, "fighter", score: 16)
      max = resource(system, fighter, "hit_points").max
      assert max == 13

      {:ok, level3} =
        Characters.apply_concept(system, fighter, "condition", "exhaustion", level: 3)

      {:ok, level4} =
        Characters.apply_concept(system, fighter, "condition", "exhaustion", level: 4)

      assert resource(system, level3, "hit_points").max == 13
      assert resource(system, level4, "hit_points").max == 6
    end

    test "a long rest reduces exhaustion by one level", %{system: system} do
      {:ok, fighter} =
        Characters.apply_concept(system, character(system, "fighter"), "condition", "exhaustion",
          level: 2
        )

      {:ok, rested} = Characters.trigger_event(system, fighter, "long_rest")
      assert [%{id: "exhaustion", level: 1}] = rested.applied_concepts

      {:ok, rested} = Characters.trigger_event(system, rested, "long_rest")
      assert rested.applied_concepts == []
    end
  end

  describe "events" do
    test "short and long rests pass 1 and 8 hours", %{system: system} do
      fighter = character(system, "fighter")

      {:ok, fighter} =
        Characters.apply_concept(system, fighter, "condition", "poisoned",
          lasts: %{"amount" => 9, "unit" => "hour"}
        )

      {:ok, short} = Characters.trigger_event(system, fighter, "short_rest")
      assert time_left(short, "poisoned") == 8 * 3600

      {:ok, long} = Characters.trigger_event(system, short, "long_rest")
      assert long.applied_concepts == []
    end

    test "turn_start ends a condition lasting until the start of the next turn", %{
      system: system
    } do
      {:ok, fighter} =
        Characters.apply_concept(system, character(system, "fighter"), "condition", "prone",
          ends_on: ["turn_start"]
        )

      {:ok, fighter} = Characters.trigger_event(system, fighter, "turn_end")
      assert [%{id: "prone"}] = fighter.applied_concepts

      {:ok, fighter} = Characters.trigger_event(system, fighter, "turn_start")
      assert fighter.applied_concepts == []
    end
  end

  defp time_left(character, id) do
    [%{durations: [%{time_left: %{remaining: remaining}}]}] =
      Enum.filter(character.applied_concepts, &(&1.id == id))

    remaining
  end
end
