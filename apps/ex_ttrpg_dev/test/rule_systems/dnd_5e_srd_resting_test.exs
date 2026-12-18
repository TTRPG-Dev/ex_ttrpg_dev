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
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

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
    system |> resources!(character) |> Map.fetch!(id)
  end

  defp current(system, character, id), do: resource(system, character, id).current

  describe "hit points" do
    test "the maximum is the character's max hit points", %{system: system} do
      fighter = character(system, "fighter")
      {_effects, values} = Characters.resolved_state!(system, fighter)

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

  describe "Hit Dice" do
    defp pools(system, character) do
      resources = resources!(system, character)
      Map.new(~w(d6 d8 d10 d12), &{&1, resources["hit_dice_" <> &1].max})
    end

    test "a single-class character has one die per level of its class", %{system: system} do
      fighter = character(system, "fighter", levels: ["fighter", "fighter"])
      assert pools(system, fighter) == %{"d6" => 0, "d8" => 0, "d10" => 3, "d12" => 0}

      barbarian = character(system, "barbarian")
      assert pools(system, barbarian) == %{"d6" => 0, "d8" => 0, "d10" => 0, "d12" => 1}
    end

    test "a fighter 3 / wizard 2 has 3 d10 and 2 d6", %{system: system} do
      multiclass =
        character(system, "fighter", levels: ["fighter", "fighter", "wizard", "wizard"])

      assert pools(system, multiclass) == %{"d6" => 2, "d8" => 0, "d10" => 3, "d12" => 0}
    end

    test "spending one during a short rest heals the roll plus the Constitution modifier", %{
      system: system
    } do
      fighter = character(system, "fighter", levels: ["fighter", "fighter"])
      # 16 hit points (no per-level rolls recorded): down to 1, so a die
      # can't heal past the max
      {:ok, fighter} = Characters.spend(system, fighter, "hit_points", 15)
      before = current(system, fighter, "hit_points")

      {:ok, rested, %{rolled: rolled, restored: restored}} =
        Characters.perform(system, fighter, "spend_hit_die_d10", during: "short_rest")

      assert rolled in 1..10
      assert restored == rolled + 2
      assert current(system, rested, "hit_points") == before + restored
      assert current(system, rested, "hit_dice_d10") == 2
    end

    test "a multiclass character picks which die to spend", %{system: system} do
      multiclass =
        character(system, "fighter", levels: ["fighter", "fighter", "wizard", "wizard"])

      {:ok, multiclass, %{rolled: rolled}} =
        Characters.perform(system, multiclass, "spend_hit_die_d6", during: "short_rest")

      assert rolled in 1..6
      assert current(system, multiclass, "hit_dice_d6") == 1
      assert current(system, multiclass, "hit_dice_d10") == 3
    end

    test "a Hit Die is spent only during a short rest", %{system: system} do
      fighter = character(system, "fighter")

      assert {:error, {:not_available_during, "spend_hit_die_d10", ["short_rest"], nil}} =
               Characters.perform(system, fighter, "spend_hit_die_d10")

      assert {:error, {:not_available_during, _, _, "long_rest"}} =
               Characters.perform(system, fighter, "spend_hit_die_d10", during: "long_rest")
    end

    test "an empty pool can't be spent from", %{system: system} do
      fighter = character(system, "fighter")

      {:ok, fighter, _} =
        Characters.perform(system, fighter, "spend_hit_die_d10", during: "short_rest")

      assert {:error, {:insufficient_resource, "hit_dice_d10", 0}} =
               Characters.perform(system, fighter, "spend_hit_die_d10", during: "short_rest")

      assert {:error, {:insufficient_resource, "hit_dice_d6", 0}} =
               Characters.perform(system, fighter, "spend_hit_die_d6", during: "short_rest")
    end

    test "a total below 0 after the modifier restores nothing", %{system: system} do
      # Constitution 2 (1 + the human's 1) is a -4 modifier, and the
      # wizard has 2 hit points: down to 1, so any heal fits.
      frail = character(system, "wizard", score: 1)
      {_effects, values} = Characters.resolved_state!(system, frail)
      assert values[{"ability", "constitution", "modifier"}] == -4

      max = current(system, frail, "hit_points")
      {:ok, frail} = Characters.spend(system, frail, "hit_points", max - 1)
      before = current(system, frail, "hit_points")

      for _ <- 1..20 do
        {:ok, rested, %{rolled: rolled}} =
          Characters.perform(system, frail, "spend_hit_die_d6", during: "short_rest")

        assert current(system, rested, "hit_points") == min(max, before + max(0, rolled - 4))
      end
    end
  end

  describe "regaining Hit Dice on a long rest" do
    defp spend_dice(system, character, size, count) do
      Enum.reduce(1..count//1, character, fn _, acc ->
        {:ok, acc, _} =
          Characters.perform(system, acc, "spend_hit_die_" <> size, during: "short_rest")

        acc
      end)
    end

    defp regain(system, character, size),
      do: Characters.perform(system, character, "regain_hit_die_" <> size, during: "long_rest")

    test "a long rest regains no dice by itself", %{system: system} do
      fighter = character(system, "fighter", levels: ["fighter", "fighter"])
      fighter = spend_dice(system, fighter, "d10", 3)
      {:ok, rested} = Characters.trigger_event(system, fighter, "long_rest")

      assert current(system, rested, "hit_dice_d10") == 0
    end

    test "a fighter 3 / wizard 2 regains up to 2 dice, of the sizes the player picks", %{
      system: system
    } do
      multiclass =
        character(system, "fighter", levels: ["fighter", "fighter", "wizard", "wizard"])

      multiclass = spend_dice(system, spend_dice(system, multiclass, "d10", 3), "d6", 2)
      {:ok, multiclass} = Characters.trigger_event(system, multiclass, "long_rest")

      {:ok, multiclass, _} = regain(system, multiclass, "d10")
      {:ok, multiclass, _} = regain(system, multiclass, "d6")

      assert {:error, {:insufficient_resource, "hit_die_regains", 0}} =
               regain(system, multiclass, "d10")

      assert current(system, multiclass, "hit_dice_d10") == 1
      assert current(system, multiclass, "hit_dice_d6") == 1
    end

    test "a fighter 1 / wizard 1 regains 1 die in total", %{system: system} do
      multiclass = character(system, "fighter", levels: ["wizard"])
      multiclass = spend_dice(system, spend_dice(system, multiclass, "d10", 1), "d6", 1)
      {:ok, multiclass} = Characters.trigger_event(system, multiclass, "long_rest")

      {:ok, multiclass, _} = regain(system, multiclass, "d6")

      assert {:error, {:insufficient_resource, "hit_die_regains", 0}} =
               regain(system, multiclass, "d10")
    end

    test "the next long rest refills the budget", %{system: system} do
      fighter = character(system, "fighter", levels: ["fighter", "fighter"])
      fighter = spend_dice(system, fighter, "d10", 3)

      {:ok, fighter} = Characters.trigger_event(system, fighter, "long_rest")
      {:ok, fighter, _} = regain(system, fighter, "d10")
      assert {:error, _} = regain(system, fighter, "d10")

      {:ok, fighter} = Characters.trigger_event(system, fighter, "long_rest")
      {:ok, fighter, _} = regain(system, fighter, "d10")
      assert current(system, fighter, "hit_dice_d10") == 2
    end

    # With each rest triggered before its actions, as the content requires,
    # the short rest empties the budget, so regaining before the long rest
    # finds nothing to spend.
    test "regaining before the long rest is refused, so the order can't add dice", %{
      system: system
    } do
      fighter = character(system, "fighter", levels: ["fighter", "fighter"])
      {:ok, fighter} = Characters.trigger_event(system, fighter, "short_rest")
      fighter = spend_dice(system, fighter, "d10", 3)

      assert {:error, {:insufficient_resource, "hit_die_regains", 0}} =
               regain(system, fighter, "d10")

      {:ok, fighter} = Characters.trigger_event(system, fighter, "long_rest")
      {:ok, fighter, _} = regain(system, fighter, "d10")
      assert {:error, _} = regain(system, fighter, "d10")

      assert current(system, fighter, "hit_dice_d10") == 1
    end

    test "budget a long rest left unused is gone after the next short rest", %{
      system: system
    } do
      fighter = character(system, "fighter", levels: ["fighter", "fighter"])
      fighter = spend_dice(system, fighter, "d10", 3)
      {:ok, fighter} = Characters.trigger_event(system, fighter, "long_rest")
      {:ok, fighter} = Characters.trigger_event(system, fighter, "short_rest")

      assert {:error, {:insufficient_resource, "hit_die_regains", 0}} =
               regain(system, fighter, "d10")
    end

    test "a pool with nothing spent can't be regained into", %{system: system} do
      fighter = character(system, "fighter")
      {:ok, fighter} = Characters.trigger_event(system, fighter, "long_rest")

      assert regain(system, fighter, "d10") ==
               {:error, {:action_unavailable, "regain_hit_die_d10"}}
    end

    test "dice are regained only during a long rest", %{system: system} do
      fighter = spend_dice(system, character(system, "fighter"), "d10", 1)

      assert {:error, {:not_available_during, "regain_hit_die_d10", ["long_rest"], "short_rest"}} =
               Characters.perform(system, fighter, "regain_hit_die_d10", during: "short_rest")
    end
  end

  describe "exhaustion" do
    defp exhaust(system, character, level) do
      {:ok, character} =
        Characters.apply_concept(system, character, "condition", "exhaustion", level: level)

      character
    end

    defp hurt(system, damage) do
      {:ok, fighter} =
        Characters.spend(system, character(system, "fighter"), "hit_points", damage)

      fighter
    end

    test "level 4 halves the hit point maximum", %{system: system} do
      exhausted = exhaust(system, character(system, "fighter"), 4)

      assert resource(system, exhausted, "hit_points") == %{current: 6, max: 6, temporary: 0}
      assert resource(system, exhaust(system, exhausted, 3), "hit_points").max == 12
    end

    test "a damaged character keeps the hit points under the halved maximum", %{
      system: system
    } do
      # 3 of 12, then halved to 6: still 3, so the long rest is allowed.
      exhausted = exhaust(system, hurt(system, 9), 4)
      assert resource(system, exhausted, "hit_points") == %{current: 3, max: 6, temporary: 0}

      {:ok, rested} = Characters.trigger_event(system, exhausted, "long_rest")
      assert [%{id: "exhaustion", level: 3}] = rested.applied_concepts
      assert resource(system, rested, "hit_points") == %{current: 12, max: 12, temporary: 0}
    end

    test "removing the exhaustion raises the maximum, not the hit points", %{system: system} do
      # 10 of 12, cut to 6 by the halving; greater restoration ends it.
      exhausted = exhaust(system, hurt(system, 2), 4)
      assert resource(system, exhausted, "hit_points").current == 6

      {:ok, restored} = Characters.remove_concept(system, exhausted, "condition", "exhaustion")
      assert resource(system, restored, "hit_points") == %{current: 6, max: 12, temporary: 0}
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
