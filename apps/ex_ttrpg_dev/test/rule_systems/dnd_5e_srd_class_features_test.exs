defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDClassFeatures do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content encodes the class features
  with limited uses as resources, recovered on the rests the SRD gives them
  (#279). These tests exercise system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  @xp [0, 300, 900, 2700, 6500, 14_000, 23_000, 34_000, 48_000, 64_000] ++
        [85_000, 100_000, 120_000, 140_000, 165_000, 195_000, 225_000, 265_000] ++
        [305_000, 355_000]

  @features ~w(rages bardic_inspiration channel_divinity wild_shape action_surge second_wind
               ki_points lay_on_hands divine_sense sorcery_points indomitable cleansing_touch
               stroke_of_luck wholeness_of_body holy_nimbus dark_ones_own_luck
               hurl_through_hell divine_intervention divine_intervention_answered)

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A human whose first class is `class` with every ability at `score`
  # (default 14, enough for any multiclass prerequisite). `levels` lists
  # the class that gained each level after the first; `equipped` the
  # equipment it wears; `subclass` the first class's subclass.
  defp character(system, class, opts) do
    levels = Keyword.get(opts, :levels, [])

    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, Keyword.get(opts, :score, 14)}
          ),
        decisions:
          [
            %Decision{scope: nil, choice: "race", selection: "human"},
            %Decision{scope: nil, choice: "class", selection: class}
          ] ++
            for subclass <- List.wrap(opts[:subclass]) do
              %Decision{scope: {"class", class}, choice: "subclass", selection: subclass}
            end,
        effects: [
          %Effect{
            target: {"character_trait", "experience_points", "total"},
            value: Enum.at(@xp, length(levels))
          }
        ],
        level_classes: levels,
        inventory:
          for id <- Keyword.get(opts, :equipped, []) do
            %InventoryItem{
              concept_type: "equipment",
              concept_id: id,
              fields: %{"equipped" => true}
            }
          end
    }
  end

  defp at_level(system, class, level),
    do: character(system, class, levels: List.duplicate(class, level - 1))

  # The class feature resources with a max above 0, as `%{id => max}`.
  defp features(system, character) do
    for {id, %{max: max}} <- resources!(system, character),
        id in @features,
        max > 0,
        into: %{},
        do: {id, max}
  end

  defp current(system, character, id), do: resources!(system, character)[id].current

  defp rest(system, character, event) do
    {:ok, rested} = Characters.trigger_event(system, character, event)
    rested
  end

  describe "maxes" do
    test "each class has its own features at its class level", %{system: system} do
      # Human: every ability 15 (14 + 1).
      cases = [
        {"barbarian", 3, %{"rages" => 3}},
        {"bard", 1, %{"bardic_inspiration" => 2}},
        {"cleric", 6, %{"channel_divinity" => 2}},
        {"druid", 2, %{"wild_shape" => 2}},
        {"fighter", 17, %{"action_surge" => 2, "second_wind" => 1, "indomitable" => 3}},
        {"monk", 5, %{"ki_points" => 5}},
        {"paladin", 3, %{"lay_on_hands" => 15, "divine_sense" => 3, "channel_divinity" => 1}},
        {"sorcerer", 4, %{"sorcery_points" => 4}},
        {"ranger", 5, %{}},
        {"rogue", 5, %{}},
        {"warlock", 5, %{}},
        {"wizard", 5, %{}}
      ]

      for {class, level, expected} <- cases do
        assert features(system, at_level(system, class, level)) == expected,
               "#{class} #{level}"
      end
    end

    test "features that start at 2nd level have none at 1st", %{system: system} do
      for class <- ~w(cleric druid monk sorcerer) do
        assert features(system, at_level(system, class, 1)) == %{}, class
      end

      assert features(system, at_level(system, "fighter", 1)) == %{"second_wind" => 1}
    end

    test "later features start at their level", %{system: system} do
      # Human: Charisma 15, a +2 modifier.
      cases = [
        {"fighter", 8, %{"action_surge" => 1, "second_wind" => 1}},
        {"fighter", 9, %{"action_surge" => 1, "second_wind" => 1, "indomitable" => 1}},
        {"fighter", 13, %{"action_surge" => 1, "second_wind" => 1, "indomitable" => 2}},
        {"rogue", 19, %{}},
        {"rogue", 20, %{"stroke_of_luck" => 1}}
      ]

      for {class, level, expected} <- cases do
        assert features(system, at_level(system, class, level)) == expected,
               "#{class} #{level}"
      end

      assert features(system, at_level(system, "paladin", 13))["cleansing_touch"] == nil
      assert features(system, at_level(system, "paladin", 14))["cleansing_touch"] == 2
    end

    test "Cleansing Touch has at least one use", %{system: system} do
      # Charisma 8, a -1 modifier.
      paladin = character(system, "paladin", score: 7, levels: List.duplicate("paladin", 13))

      assert features(system, paladin)["cleansing_touch"] == 1
    end

    test "subclass features need the subclass and its level", %{system: system} do
      cases = [
        {"monk", "way_of_the_open_hand", 5, nil, "wholeness_of_body"},
        {"monk", "way_of_the_open_hand", 6, 1, "wholeness_of_body"},
        {"paladin", "oath_of_devotion", 19, nil, "holy_nimbus"},
        {"paladin", "oath_of_devotion", 20, 1, "holy_nimbus"},
        {"warlock", "the_fiend", 5, nil, "dark_ones_own_luck"},
        {"warlock", "the_fiend", 6, 1, "dark_ones_own_luck"},
        {"warlock", "the_fiend", 13, nil, "hurl_through_hell"},
        {"warlock", "the_fiend", 14, 1, "hurl_through_hell"}
      ]

      for {class, subclass, level, expected, id} <- cases do
        with_subclass =
          character(system, class,
            subclass: subclass,
            levels: List.duplicate(class, level - 1)
          )

        assert features(system, with_subclass)[id] == expected, "#{id} at #{level}"
        # Without the subclass, none.
        assert features(system, at_level(system, class, 20))[id] == nil, id
      end
    end

    test "a cleric 6 / paladin 3 has the cleric's two Channel Divinity uses, not three",
         %{system: system} do
      levels = List.duplicate("cleric", 5) ++ List.duplicate("paladin", 3)
      multiclass = character(system, "cleric", levels: levels)

      assert features(system, multiclass)["channel_divinity"] == 2
    end
  end

  describe "Second Wind" do
    test "heals 1d10 + the fighter level, once per rest", %{system: system} do
      fighter = at_level(system, "fighter", 3)
      max = current(system, fighter, "hit_points")
      {:ok, fighter} = Characters.spend(system, fighter, "hit_points", max - 1)

      {:ok, healed, %{rolled: rolled, restored: restored}} =
        Characters.perform(system, fighter, "second_wind")

      assert rolled in 1..10
      assert restored == rolled + 3
      assert current(system, healed, "hit_points") == 1 + restored
      assert current(system, healed, "second_wind") == 0

      assert Characters.perform(system, healed, "second_wind") ==
               {:error, {:insufficient_resource, "second_wind", 0}}

      {:ok, _again, _} =
        Characters.perform(system, rest(system, healed, "short_rest"), "second_wind")
    end

    test "a character without a fighter level can't use it", %{system: system} do
      assert Characters.perform(system, at_level(system, "wizard", 3), "second_wind") ==
               {:error, {:insufficient_resource, "second_wind", 0}}
    end
  end

  describe "Wholeness of Body" do
    test "heals three times the monk level, once per long rest", %{system: system} do
      monk =
        character(system, "monk",
          subclass: "way_of_the_open_hand",
          levels: List.duplicate("monk", 6)
        )

      max = current(system, monk, "hit_points")
      {:ok, monk} = Characters.spend(system, monk, "hit_points", max - 1)

      {:ok, healed, %{restored: 21}} = Characters.perform(system, monk, "wholeness_of_body")

      assert current(system, healed, "hit_points") == 22
      assert current(system, healed, "wholeness_of_body") == 0

      assert Characters.perform(system, rest(system, healed, "short_rest"), "wholeness_of_body") ==
               {:error, {:insufficient_resource, "wholeness_of_body", 0}}

      {:ok, _again, _} =
        Characters.perform(system, rest(system, healed, "long_rest"), "wholeness_of_body")
    end
  end

  describe "unlimited uses" do
    defp unlimited?(system, character, id), do: resources!(system, character)[id].unlimited

    test "rages at 20th level, Wild Shape at the druid's 20th", %{system: system} do
      refute unlimited?(system, at_level(system, "barbarian", 19), "rages")
      assert unlimited?(system, at_level(system, "barbarian", 20), "rages")
      refute unlimited?(system, at_level(system, "druid", 19), "wild_shape")
      assert unlimited?(system, at_level(system, "druid", 20), "wild_shape")
    end

    test "a 20th-level barbarian rages past the Rages column's 6", %{system: system} do
      barbarian =
        Enum.reduce(1..7, at_level(system, "barbarian", 20), fn _, barbarian ->
          {:ok, raged, _} = Characters.perform(system, barbarian, "rage")
          {:ok, calm} = Characters.remove_concept(system, raged, "condition", "raging")
          calm
        end)

      assert %{max: 6, current: 0, unlimited: true} = resources!(system, barbarian)["rages"]
      {:ok, _raging, _} = Characters.perform(system, barbarian, "rage")
    end

    test "Relentless Rage's DC rises by 5 with each use and resets on a short rest",
         %{system: system} do
      dc = fn character ->
        {:ok, {_effects, resolved}} = Characters.resolved_state(system, character)
        resolved[{"class", "barbarian", "relentless_rage_dc"}]
      end

      refute unlimited?(system, at_level(system, "barbarian", 10), "relentless_rage")
      assert dc.(at_level(system, "barbarian", 10)) == 0

      barbarian = at_level(system, "barbarian", 11)
      assert unlimited?(system, barbarian, "relentless_rage")
      assert dc.(barbarian) == 10

      {:ok, once} = Characters.spend(system, barbarian, "relentless_rage", 1)
      {:ok, twice} = Characters.spend(system, once, "relentless_rage", 1)
      assert {dc.(once), dc.(twice)} == {15, 20}

      assert dc.(rest(system, twice, "short_rest")) == 10
    end
  end

  describe "Divine Intervention" do
    test "succeeds on a roll at or under the cleric level", %{system: system} do
      cleric = at_level(system, "cleric", 10)

      for _ <- 1..50 do
        {:ok, after_call, %{roll: roll}} =
          Characters.perform(system, cleric, "divine_intervention")

        {failed, answered} =
          {current(system, after_call, "divine_intervention"),
           current(system, after_call, "divine_intervention_answered")}

        if roll <= 10,
          do: assert({failed, answered} == {1, 0}, "roll #{roll}"),
          else: assert({failed, answered} == {0, 1}, "roll #{roll}")
      end
    end

    test "always succeeds at 20th level", %{system: system} do
      cleric = at_level(system, "cleric", 20)

      for _ <- 1..20 do
        {:ok, after_call, _} = Characters.perform(system, cleric, "divine_intervention")
        assert current(system, after_call, "divine_intervention_answered") == 0
      end
    end

    test "a failed call comes back on a long rest, an answered one only when restored",
         %{system: system} do
      cleric = at_level(system, "cleric", 10)
      unavailable = {:error, {:action_unavailable, "divine_intervention"}}

      {:ok, failed} = Characters.spend(system, cleric, "divine_intervention", 1)
      assert Characters.perform(system, failed, "divine_intervention") == unavailable

      {:ok, _, _} =
        Characters.perform(system, rest(system, failed, "long_rest"), "divine_intervention")

      {:ok, answered} = Characters.spend(system, cleric, "divine_intervention_answered", 1)
      rested = rest(system, answered, "long_rest")
      assert Characters.perform(system, rested, "divine_intervention") == unavailable

      # 7 days on: the caller restores it.
      {:ok, waited} = Characters.restore(system, rested, "divine_intervention_answered", 1)
      {:ok, _, _} = Characters.perform(system, waited, "divine_intervention")
    end

    test "starts at 10th level", %{system: system} do
      assert features(system, at_level(system, "cleric", 9)) == %{"channel_divinity" => 2}

      assert %{"divine_intervention" => 1, "divine_intervention_answered" => 1} =
               features(system, at_level(system, "cleric", 10))
    end
  end

  describe "raging" do
    defp raging(system, opts \\ []) do
      barbarian = character(system, "barbarian", opts)
      {:ok, raging} = Characters.apply_concept(system, barbarian, "condition", "raging")
      raging
    end

    test "gives advantage on Strength saves and Athletics checks", %{system: system} do
      raging = raging(system)

      assert %{mode: :advantage} = Characters.roll!(system, raging, "saving_throw", "strength")
      assert %{mode: :advantage} = Characters.roll!(system, raging, "skill_check", "athletics")
      assert %{mode: :normal} = Characters.roll!(system, raging, "saving_throw", "dexterity")
      assert %{mode: :normal} = Characters.roll!(system, raging, "skill_check", "acrobatics")
    end

    test "gives nothing in heavy armor", %{system: system} do
      in_plate = raging(system, equipped: ["plate"])

      assert %{mode: :normal} = Characters.roll!(system, in_plate, "saving_throw", "strength")
      assert %{mode: :normal} = Characters.roll!(system, in_plate, "skill_check", "athletics")
    end

    test "raging spends a rage and applies the condition", %{system: system} do
      barbarian = at_level(system, "barbarian", 1)
      {:ok, raging, _result} = Characters.perform(system, barbarian, "rage")

      assert current(system, raging, "rages") == 1
      assert Enum.map(raging.applied_concepts, & &1.id) == ["raging"]
      assert %{mode: :advantage} = Characters.roll!(system, raging, "saving_throw", "strength")

      {:ok, raging, _result} = Characters.perform(system, raging, "rage")

      assert Characters.perform(system, raging, "rage") ==
               {:error, {:insufficient_resource, "rages", 0}}
    end

    test "ends when the barbarian drops to 0 hit points", %{system: system} do
      raging = raging(system)
      max = current(system, raging, "hit_points")
      {:ok, down} = Characters.spend(system, raging, "hit_points", max)

      assert Enum.map(down.applied_concepts, & &1.id) == ["unconscious"]
    end

    test "lasts 1 minute", %{system: system} do
      {:ok, later} = Characters.pass_time(system, raging(system), 9, "round")
      assert Enum.map(later.applied_concepts, & &1.id) == ["raging"]

      {:ok, later} = Characters.pass_time(system, later, 1, "round")
      assert later.applied_concepts == []
    end
  end

  describe "recovery" do
    test "Action Surge comes back on a short rest", %{system: system} do
      fighter = at_level(system, "fighter", 2)
      {:ok, fighter} = Characters.spend(system, fighter, "action_surge", 1)
      assert current(system, fighter, "action_surge") == 0

      assert current(system, rest(system, fighter, "short_rest"), "action_surge") == 1
    end

    test "Rages come back on a long rest only", %{system: system} do
      barbarian = at_level(system, "barbarian", 3)
      {:ok, barbarian} = Characters.spend(system, barbarian, "rages", 2)

      assert current(system, rest(system, barbarian, "short_rest"), "rages") == 1
      assert current(system, rest(system, barbarian, "long_rest"), "rages") == 3
    end

    test "Bardic Inspiration comes back on a short rest from 5th level", %{system: system} do
      for {level, after_short_rest} <- [{4, 0}, {5, 2}] do
        bard = at_level(system, "bard", level)
        {:ok, bard} = Characters.spend(system, bard, "bardic_inspiration", 2)

        assert current(system, rest(system, bard, "short_rest"), "bardic_inspiration") ==
                 after_short_rest

        assert current(system, rest(system, bard, "long_rest"), "bardic_inspiration") == 2
      end
    end

    test "a 20th-level sorcerer regains 4 sorcery points on a short rest", %{system: system} do
      for {level, after_short_rest} <- [{19, 9}, {20, 14}] do
        sorcerer = at_level(system, "sorcerer", level)
        {:ok, sorcerer} = Characters.spend(system, sorcerer, "sorcery_points", 10)

        assert current(system, rest(system, sorcerer, "short_rest"), "sorcery_points") ==
                 after_short_rest
      end
    end

    test "Indomitable comes back on a long rest only", %{system: system} do
      fighter = at_level(system, "fighter", 13)
      {:ok, fighter} = Characters.spend(system, fighter, "indomitable", 2)

      assert current(system, rest(system, fighter, "short_rest"), "indomitable") == 0
      assert current(system, rest(system, fighter, "long_rest"), "indomitable") == 2
    end

    test "Stroke of Luck comes back on a short rest", %{system: system} do
      rogue = at_level(system, "rogue", 20)
      {:ok, rogue} = Characters.spend(system, rogue, "stroke_of_luck", 1)

      assert current(system, rest(system, rogue, "short_rest"), "stroke_of_luck") == 1
    end

    test "Dark One's Own Luck comes back on a short rest, Hurl Through Hell on a long one",
         %{system: system} do
      warlock =
        character(system, "warlock", subclass: "the_fiend", levels: List.duplicate("warlock", 13))

      {:ok, warlock} = Characters.spend(system, warlock, "dark_ones_own_luck", 1)
      {:ok, warlock} = Characters.spend(system, warlock, "hurl_through_hell", 1)

      short = rest(system, warlock, "short_rest")
      assert current(system, short, "dark_ones_own_luck") == 1
      assert current(system, short, "hurl_through_hell") == 0
      assert current(system, rest(system, short, "long_rest"), "hurl_through_hell") == 1
    end

    test "Superior Inspiration regains one use on rolling initiative with none left",
         %{system: system} do
      # Charisma 15: two uses. {level, uses spent, uses after initiative}.
      for {level, spent, after_initiative} <- [{19, 2, 0}, {20, 2, 1}, {20, 1, 1}] do
        {:ok, bard} =
          Characters.spend(system, at_level(system, "bard", level), "bardic_inspiration", spent)

        assert current(system, rest(system, bard, "roll_initiative"), "bardic_inspiration") ==
                 after_initiative,
               "level #{level}, spent #{spent}"
      end
    end

    test "Perfect Self regains 4 ki points on rolling initiative with none left",
         %{system: system} do
      monk = at_level(system, "monk", 20)
      {:ok, empty} = Characters.spend(system, monk, "ki_points", 20)
      assert current(system, rest(system, empty, "roll_initiative"), "ki_points") == 4

      {:ok, one_left} = Characters.spend(system, monk, "ki_points", 19)
      assert current(system, rest(system, one_left, "roll_initiative"), "ki_points") == 1

      {:ok, below} = Characters.spend(system, at_level(system, "monk", 19), "ki_points", 19)
      assert current(system, rest(system, below, "roll_initiative"), "ki_points") == 0
    end

    test "a fighter / barbarian recovers each class's features on its own rests",
         %{system: system} do
      fighter_barbarian =
        character(system, "fighter", levels: ["fighter", "barbarian", "barbarian"])

      assert features(system, fighter_barbarian) == %{
               "action_surge" => 1,
               "second_wind" => 1,
               "rages" => 2
             }

      {:ok, spent} = Characters.spend(system, fighter_barbarian, "action_surge", 1)
      {:ok, spent} = Characters.spend(system, spent, "rages", 1)

      short = rest(system, spent, "short_rest")
      assert current(system, short, "action_surge") == 1
      assert current(system, short, "rages") == 1

      assert current(system, rest(system, short, "long_rest"), "rages") == 2
    end
  end
end
