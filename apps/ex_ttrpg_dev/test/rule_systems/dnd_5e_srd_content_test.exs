defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDContent do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content computes the values the SRD
  states. These tests exercise system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems

  @abilities ~w(strength dexterity constitution intelligence wisdom charisma)

  # XP threshold for each level, from the SRD's Character Advancement table.
  @level_xp %{
    1 => 0,
    2 => 300,
    3 => 900,
    4 => 2_700,
    5 => 6_500,
    6 => 14_000,
    7 => 23_000,
    8 => 34_000,
    9 => 48_000,
    10 => 64_000,
    11 => 85_000,
    12 => 100_000,
    13 => 120_000,
    14 => 140_000,
    15 => 165_000,
    16 => 195_000,
    17 => 225_000,
    18 => 265_000,
    19 => 305_000,
    20 => 355_000
  }

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # Builds a character with every ability base score set to `scores[ability]`
  # (default 10), the given root/scoped decisions, level and equipped items.
  defp character(system, opts) do
    scores = Keyword.get(opts, :scores, %{})
    level = Keyword.get(opts, :level, 1)

    generated =
      Map.new(@abilities, fn a -> {{"ability", a, "base_score"}, Map.get(scores, a, 10)} end)

    inventory =
      opts
      |> Keyword.get(:equipped, [])
      |> Enum.map(fn id ->
        %InventoryItem{concept_type: "equipment", concept_id: id, fields: %{"equipped" => true}}
      end)

    xp = %Effect{
      target: {"character_trait", "experience_points", "total"},
      value: Map.fetch!(@level_xp, level)
    }

    base = Character.gen_character!(system)

    %{
      base
      | generated_values: Map.merge(base.generated_values, generated),
        decisions: Keyword.get(opts, :decisions, []),
        inventory: inventory,
        effects: [xp],
        level_classes: Keyword.get(opts, :level_classes, [])
    }
  end

  defp resolve(system, opts) do
    {_effects, values} = Characters.resolved_state!(system, character(system, opts))
    values
  end

  defp root(type, id), do: %Decision{scope: nil, choice: type, selection: id}

  defp node(values, type, id, field), do: Map.fetch!(values, {type, id, field})

  defp ac(values), do: node(values, "character_trait", "armor_class", "total")

  defp class_values(system, class, level, opts \\ []) do
    resolve(system, [decisions: [root("class", class)], level: level] ++ opts)
  end

  describe "character level" do
    # SRD 5.0, "Beyond 1st Level", Character Advancement table.
    test "follows the SRD's experience points, including the top levels", %{system: system} do
      level = fn xp ->
        base = character(system, [])
        effects = [%Effect{target: {"character_trait", "experience_points", "total"}, value: xp}]
        {_effects, values} = Characters.resolved_state!(system, %{base | effects: effects})
        node(values, "character_trait", "character_level", "level")
      end

      for {xp, expected} <- [
            {225_000, 17},
            {264_999, 17},
            {265_000, 18},
            {304_999, 18},
            {305_000, 19},
            {354_999, 19},
            {355_000, 20}
          ] do
        assert level.(xp) == expected, "#{xp} XP"
      end
    end
  end

  describe "armor worn" do
    test "counts equipped body armor, heavy armor and shields", %{system: system} do
      values = resolve(system, equipped: ["plate", "shield"])

      assert values[{"character_trait", "armor_worn", "body"}] == 1
      assert values[{"character_trait", "armor_worn", "heavy"}] == 1
      assert values[{"character_trait", "armor_worn", "shield"}] == 1
    end

    test "is zero with nothing equipped", %{system: system} do
      values = resolve(system, [])

      assert values[{"character_trait", "armor_worn", "body"}] == 0
      assert values[{"character_trait", "armor_worn", "shield"}] == 0
    end
  end

  describe "barbarian" do
    test "Unarmored Defense adds Con to AC without body armor, shield allowed", %{system: system} do
      scores = %{"dexterity" => 14, "constitution" => 16}

      assert ac(class_values(system, "barbarian", 1, scores: scores)) == 15
      assert ac(class_values(system, "barbarian", 1, scores: scores, equipped: ["shield"])) == 17

      assert ac(class_values(system, "barbarian", 1, scores: scores, equipped: ["chain_mail"])) ==
               16
    end

    test "rages and rage damage follow the class table", %{system: system} do
      for {level, rages, damage} <- [{1, 2, 2}, {3, 3, 2}, {9, 4, 3}, {16, 5, 4}, {17, 6, 4}] do
        values = class_values(system, "barbarian", level)
        assert node(values, "class", "barbarian", "rages") == rages
        assert node(values, "class", "barbarian", "rage_damage") == damage
      end

      assert node(class_values(system, "barbarian", 19), "class", "barbarian", "rages_unlimited") ==
               false

      assert node(class_values(system, "barbarian", 20), "class", "barbarian", "rages_unlimited")
    end

    test "Fast Movement adds 10 ft from 5th level unless in heavy armor", %{system: system} do
      speed = &node(&1, "character_trait", "speed", "amount")

      assert speed.(class_values(system, "barbarian", 4)) == 0
      assert speed.(class_values(system, "barbarian", 5)) == 10
      assert speed.(class_values(system, "barbarian", 5, equipped: ["chain_shirt"])) == 10
      assert speed.(class_values(system, "barbarian", 5, equipped: ["plate"])) == 0
    end

    test "Primal Champion raises Strength and Constitution by 4 at 20th level", %{system: system} do
      values = class_values(system, "barbarian", 20)

      assert node(values, "ability", "strength", "total_score") == 14
      assert node(values, "ability", "constitution", "total_score") == 14

      assert node(class_values(system, "barbarian", 19), "ability", "strength", "total_score") ==
               10
    end
  end

  describe "bard" do
    test "Bardic Inspiration die and uses follow the class table", %{system: system} do
      for {level, die} <- [{1, 6}, {5, 8}, {10, 10}, {15, 12}] do
        assert node(
                 class_values(system, "bard", level),
                 "class",
                 "bard",
                 "bardic_inspiration_die"
               ) ==
                 die
      end

      uses =
        &node(
          class_values(system, "bard", 1, scores: %{"charisma" => &1}),
          "class",
          "bard",
          "bardic_inspiration_uses"
        )

      assert uses.(16) == 3
      assert uses.(8) == 1

      fighter = class_values(system, "fighter", 1, scores: %{"charisma" => 16})
      assert node(fighter, "class", "bard", "bardic_inspiration_uses") == 0
    end

    test "Song of Rest starts at 2nd level", %{system: system} do
      assert node(class_values(system, "bard", 1), "class", "bard", "song_of_rest_die") == 0
      assert node(class_values(system, "bard", 2), "class", "bard", "song_of_rest_die") == 6
      assert node(class_values(system, "bard", 17), "class", "bard", "song_of_rest_die") == 12
    end
  end

  describe "cleric" do
    test "Channel Divinity uses and Destroy Undead CR follow the class table", %{system: system} do
      for {level, uses, cr} <- [
            {1, 0, 0},
            {2, 1, 0},
            {5, 1, 0.5},
            {6, 2, 0.5},
            {17, 2, 4},
            {18, 3, 4}
          ] do
        values = class_values(system, "cleric", level)
        assert node(values, "class", "cleric", "channel_divinity_uses") == uses
        assert node(values, "class", "cleric", "destroy_undead_cr") == cr
      end
    end
  end

  describe "druid" do
    test "Wild Shape limits follow the Beast Shapes table", %{system: system} do
      at4 = class_values(system, "druid", 4)
      assert node(at4, "class", "druid", "wild_shape_max_cr") == 0.5
      assert node(at4, "class", "druid", "wild_shape_swim") == 1
      assert node(at4, "class", "druid", "wild_shape_fly") == 0

      at8 = class_values(system, "druid", 8)
      assert node(at8, "class", "druid", "wild_shape_max_cr") == 1
      assert node(at8, "class", "druid", "wild_shape_fly") == 1
    end

    test "Wild Shape uses start at 2nd level and become unlimited at 20th", %{system: system} do
      assert node(class_values(system, "druid", 1), "class", "druid", "wild_shape_uses") == 0
      assert node(class_values(system, "druid", 2), "class", "druid", "wild_shape_uses") == 2
      refute node(class_values(system, "druid", 19), "class", "druid", "wild_shape_unlimited")
      assert node(class_values(system, "druid", 20), "class", "druid", "wild_shape_unlimited")
    end
  end

  describe "fighter" do
    test "Action Surge, Indomitable and Extra Attack follow the class table", %{system: system} do
      for {level, surge, indomitable, attacks} <- [
            {1, 0, 0, 1},
            {2, 1, 0, 1},
            {5, 1, 0, 2},
            {9, 1, 1, 2},
            {11, 1, 1, 3},
            {17, 2, 3, 3},
            {20, 2, 3, 4}
          ] do
        values = class_values(system, "fighter", level)
        assert node(values, "class", "fighter", "action_surge_uses") == surge
        assert node(values, "class", "fighter", "indomitable_uses") == indomitable
        assert node(values, "class", "fighter", "attacks_per_action") == attacks
      end
    end

    test "Second Wind heals 1d10 + fighter level", %{system: system} do
      assert node(class_values(system, "fighter", 7), "class", "fighter", "second_wind_bonus") ==
               7
    end

    test "Champion critical range widens at 3rd and 15th level", %{system: system} do
      for {level, range} <- [{2, 20}, {3, 19}, {15, 18}] do
        assert node(class_values(system, "fighter", level), "class", "champion", "critical_range") ==
                 range
      end
    end
  end

  describe "monk" do
    test "Unarmored Defense adds Wis to AC without armor or shield", %{system: system} do
      scores = %{"dexterity" => 14, "wisdom" => 16}

      assert ac(class_values(system, "monk", 1, scores: scores)) == 15
      assert ac(class_values(system, "monk", 1, scores: scores, equipped: ["shield"])) == 14
    end

    test "Unarmored Movement applies only without armor or shield", %{system: system} do
      speed = &node(&1, "character_trait", "speed", "amount")

      assert speed.(class_values(system, "monk", 1)) == 0
      assert speed.(class_values(system, "monk", 6)) == 15
      assert speed.(class_values(system, "monk", 18)) == 30
      assert speed.(class_values(system, "monk", 6, equipped: ["shield"])) == 0
    end

    test "Martial Arts die, ki points and ki save DC", %{system: system} do
      for {level, die, ki} <- [{1, 4, 0}, {2, 4, 2}, {5, 6, 5}, {11, 8, 11}, {17, 10, 17}] do
        values = class_values(system, "monk", level)
        assert node(values, "class", "monk", "martial_arts_die") == die
        assert node(values, "class", "monk", "ki_points") == ki
      end

      values = class_values(system, "monk", 1, scores: %{"wisdom" => 16})
      assert node(values, "class", "monk", "ki_save_dc") == 13
    end
  end

  describe "paladin" do
    test "Lay on Hands pool and Divine Sense uses", %{system: system} do
      values = class_values(system, "paladin", 3, scores: %{"charisma" => 14})

      assert node(values, "class", "paladin", "lay_on_hands_pool") == 15
      assert node(values, "class", "paladin", "divine_sense_uses") == 3

      low_charisma = class_values(system, "paladin", 1, scores: %{"charisma" => 6})
      assert node(low_charisma, "class", "paladin", "divine_sense_uses") == 0

      fighter = class_values(system, "fighter", 1, scores: %{"charisma" => 14})
      assert node(fighter, "class", "paladin", "divine_sense_uses") == 0
    end

    test "Aura of Protection adds Cha (min +1) to saves from 6th level", %{system: system} do
      dex_save = &node(&1, "saving_throw", "dexterity", "modifier")

      assert dex_save.(class_values(system, "paladin", 5, scores: %{"charisma" => 14})) == 0
      assert dex_save.(class_values(system, "paladin", 6, scores: %{"charisma" => 14})) == 2
      assert dex_save.(class_values(system, "paladin", 6, scores: %{"charisma" => 8})) == 1

      at18 = class_values(system, "paladin", 18)
      assert node(at18, "class", "paladin", "aura_range") == 30
    end
  end

  describe "ranger" do
    test "favored enemies and terrains grow at the class-table levels", %{system: system} do
      for {level, enemies, terrains} <- [{1, 1, 1}, {6, 2, 2}, {10, 2, 3}, {14, 3, 3}] do
        values = class_values(system, "ranger", level)
        assert node(values, "class", "ranger", "favored_enemies") == enemies
        assert node(values, "class", "ranger", "favored_terrains") == terrains
      end
    end
  end

  describe "rogue" do
    test "Sneak Attack dice are half rogue level, rounded up", %{system: system} do
      for {level, dice} <- [{1, 1}, {2, 1}, {3, 2}, {19, 10}, {20, 10}] do
        assert node(class_values(system, "rogue", level), "class", "rogue", "sneak_attack_dice") ==
                 dice
      end
    end
  end

  describe "sorcerer" do
    test "sorcery points and metamagic known follow the class table", %{system: system} do
      for {level, points, metamagic} <- [
            {1, 0, 0},
            {2, 2, 0},
            {3, 3, 2},
            {10, 10, 3},
            {17, 17, 4}
          ] do
        values = class_values(system, "sorcerer", level)
        assert node(values, "class", "sorcerer", "sorcery_points") == points
        assert node(values, "class", "sorcerer", "metamagic_known") == metamagic
      end
    end

    test "Draconic Resilience: AC 13 + Dex unarmored and +1 HP per level", %{system: system} do
      draconic = [
        root("class", "sorcerer"),
        %Decision{
          scope: {"class", "sorcerer"},
          choice: "subclass",
          selection: "draconic_bloodline"
        }
      ]

      scores = %{"dexterity" => 14}
      hp = &node(&1, "character_trait", "max_hit_points", "points")

      assert ac(resolve(system, decisions: draconic, scores: scores)) == 15

      assert ac(resolve(system, decisions: draconic, scores: scores, equipped: ["leather_armor"])) ==
               13

      plain = class_values(system, "sorcerer", 4)
      with_bloodline = resolve(system, decisions: draconic, level: 4)
      assert hp.(with_bloodline) - hp.(plain) == 4
    end
  end

  describe "warlock" do
    test "invocations known and Mystic Arcanum follow the class table", %{system: system} do
      for {level, invocations, arcanum} <- [
            {1, 0, 0},
            {2, 2, 0},
            {5, 3, 0},
            {11, 5, 6},
            {13, 6, 7},
            {18, 8, 9}
          ] do
        values = class_values(system, "warlock", level)
        assert node(values, "class", "warlock", "invocations_known") == invocations
        assert node(values, "class", "warlock", "mystic_arcanum_level") == arcanum
      end
    end
  end

  describe "wizard" do
    test "Arcane Recovery recovers half wizard level in slot levels, rounded up", %{
      system: system
    } do
      for {level, slots} <- [{1, 1}, {4, 2}, {5, 3}] do
        assert node(
                 class_values(system, "wizard", level),
                 "class",
                 "wizard",
                 "arcane_recovery_levels"
               ) ==
                 slots
      end
    end
  end

  describe "backgrounds" do
    test "Acolyte adds proficiency bonus to Insight and Religion", %{system: system} do
      values = resolve(system, decisions: [root("background", "acolyte")])

      assert node(values, "skill", "insight", "modifier") == 2
      assert node(values, "skill", "religion", "modifier") == 2
      assert node(values, "skill", "arcana", "modifier") == 0
    end

    # A character saved before skill choices were gated could hold Insight
    # from both its background and its class.
    test "proficiency from two sources adds the bonus once", %{system: system} do
      insight = %Decision{
        scope: {"class", "cleric"},
        choice: "skill_proficiency_1",
        selection: "insight"
      }

      values =
        resolve(system,
          decisions: [root("class", "cleric"), root("background", "acolyte"), insight]
        )

      assert node(values, "skill", "insight", "proficiency") == 2
      assert node(values, "skill", "insight", "modifier") == 2
    end
  end

  describe "skill choices" do
    defp skill_choice(class_id, choice_id, skill_id) do
      %Decision{scope: {"class", class_id}, choice: choice_id, selection: skill_id}
    end

    # #239: a rogue who chose Stealth multiclasses into ranger.
    test "a multiclass skill choice leaves out skills the first class gave", %{system: system} do
      character =
        character(system,
          decisions: [
            root("class", "rogue"),
            skill_choice("rogue", "skill_proficiency_1", "stealth")
          ],
          level: 2,
          level_classes: ["ranger"]
        )

      {_effects, resolved} = Characters.resolved_state!(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)

      ranger_skill =
        Enum.find(
          choices,
          &(Map.get(&1, :scope_id) == "ranger" and &1.id == "skill_proficiency_1")
        )

      refute "stealth" in ranger_skill.options
      assert "survival" in ranger_skill.options
    end

    test "a class skill choice leaves out skills the background gave", %{system: system} do
      character =
        character(system, decisions: [root("class", "cleric"), root("background", "acolyte")])

      choice_def =
        Characters.fetch_choice_def!(system, {"class", "cleric"}, "skill_proficiency_1")

      assert Characters.valid_sub_choices(system, {"class", "cleric"}, choice_def, character) ==
               {:ok, ["history", "medicine", "persuasion"]}
    end
  end

  describe "multiclassing" do
    # fighter 1, barbarian 2, fighter 3: fighter 3 / barbarian 2
    defp fighter_barbarian(system) do
      resolve(system,
        decisions: [root("class", "fighter")],
        level: 5,
        level_classes: ["barbarian", "barbarian", "fighter", "fighter"]
      )
    end

    test "class features follow each class's own level", %{system: system} do
      values = fighter_barbarian(system)

      assert node(values, "class", "fighter", "level") == 3
      assert node(values, "class", "barbarian", "level") == 2
      assert node(values, "class", "fighter", "second_wind_bonus") == 3
      assert node(values, "class", "fighter", "attacks_per_action") == 1
      assert node(values, "class", "barbarian", "rages") == 2
    end

    test "proficiency bonus follows the total level", %{system: system} do
      assert node(fighter_barbarian(system), "character_trait", "proficiency_bonus", "bonus") == 3
    end

    test "only the first class grants saving throw proficiencies", %{system: system} do
      values =
        resolve(system,
          decisions: [root("class", "fighter")],
          level: 5,
          level_classes: ["wizard", "wizard", "fighter", "fighter"]
        )

      saves =
        Map.new(~w(strength constitution intelligence wisdom), fn ability ->
          {ability, node(values, "saving_throw", ability, "modifier")}
        end)

      # proficiency bonus +3 at level 5; every ability modifier is 0
      assert saves == %{"strength" => 3, "constitution" => 3, "intelligence" => 0, "wisdom" => 0}
    end

    test "only the first class grants first-level hit points; Con counts every level",
         %{system: system} do
      values =
        resolve(system,
          decisions: [root("class", "fighter")],
          scores: %{"constitution" => 14},
          level: 5,
          level_classes: ["wizard", "wizard", "fighter", "fighter"]
        )

      # fighter 1st level: 10 + 2; Con +2 for each of the 4 later levels.
      # Hit dice rolled for later levels are progression decisions (none here).
      assert node(values, "character_trait", "max_hit_points", "points") == 20
    end

    test "taking a class needs its prerequisite and the current class's", %{system: system} do
      wizard = fn scores ->
        character(system, decisions: [root("class", "wizard")], scores: scores)
      end

      # fighter needs Str 13 or Dex 13; wizard (the current class) needs Int 13
      assert {:error, {:multiclass_prerequisite_not_met, "fighter"}} =
               Characters.level_up(system, wizard.(%{"intelligence" => 13}), class: "fighter")

      assert {:error, {:multiclass_prerequisite_not_met, "wizard"}} =
               Characters.level_up(system, wizard.(%{"dexterity" => 13}), class: "fighter")

      assert {:ok, _} =
               Characters.level_up(system, wizard.(%{"dexterity" => 13, "intelligence" => 13}),
                 class: "fighter"
               )
    end

    test "a multiclassed rogue grants light armor, thieves' tools and one skill",
         %{system: system} do
      character =
        character(system,
          decisions: [root("class", "wizard")],
          level: 2,
          level_classes: ["rogue"]
        )

      meta = Characters.concept_metadata(system, character, {"class", "rogue"})
      assert meta["armor_proficiencies"] == ["Light Armor"]
      assert meta["tool_proficiencies"] == ["Thieves' Tools"]
      refute Map.has_key?(meta, "weapon_proficiencies")

      {_effects, resolved} = Characters.resolved_state!(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)

      rogue_choices =
        for %{scope_id: "rogue", id: id} <- choices, do: id

      assert Enum.sort(rogue_choices) == ["skill_proficiency_1", "subclass"]
    end

    test "a multiclassed rogue grants no weapon proficiencies", %{system: system} do
      values =
        resolve(system,
          decisions: [root("class", "wizard")],
          level: 2,
          level_classes: ["rogue"]
        )

      # rapier: a rogue weapon, but not a wizard's or a multiclassed rogue's
      assert node(values, "equipment", "rapier", "is_proficient") == 0
    end

    test "Unarmored Defense isn't gained twice", %{system: system} do
      # barbarian 1 / monk 1, Dex +0, Con +2, Wis +3: 10 + Dex + Con only
      values =
        resolve(system,
          decisions: [root("class", "barbarian")],
          scores: %{"constitution" => 14, "wisdom" => 16},
          level: 2,
          level_classes: ["monk"]
        )

      assert ac(values) == 12
    end

    test "Draconic Resilience and Unarmored Defense don't stack; the better applies",
         %{system: system} do
      sorcerer = %Decision{
        scope: {"class", "sorcerer"},
        choice: "subclass",
        selection: "draconic_bloodline"
      }

      # barbarian 1 / draconic sorcerer 1, Dex +0: Con +2 loses to the +3
      values =
        resolve(system,
          decisions: [root("class", "barbarian"), sorcerer],
          scores: %{"constitution" => 14},
          level: 2,
          level_classes: ["sorcerer"]
        )

      assert ac(values) == 13

      # with Con +4, Unarmored Defense is the better one
      values =
        resolve(system,
          decisions: [root("class", "barbarian"), sorcerer],
          scores: %{"constitution" => 18},
          level: 2,
          level_classes: ["sorcerer"]
        )

      assert ac(values) == 14
    end

    test "a class the character doesn't have resolves its table at level 0", %{system: system} do
      values = fighter_barbarian(system)

      assert node(values, "class", "wizard", "level") == 0
      assert node(values, "class", "wizard", "asi_slots") == 0
    end
  end

  describe "multiclass spellcasting" do
    defp slots(values),
      do: for(n <- 1..9, do: node(values, "character_trait", "spell_slots", "level_#{n}"))

    # `first` holds level 1; `record` the classes that gained levels 2 and up.
    defp multiclass(system, first, record, opts \\ []) do
      resolve(
        system,
        [decisions: [root("class", first)], level: length(record) + 1, level_classes: record] ++
          opts
      )
    end

    test "slots come from the combined caster level (SRD example: ranger 4 / wizard 3)",
         %{system: system} do
      values = multiclass(system, "ranger", ~w(ranger ranger ranger wizard wizard wizard))
      assert slots(values) == [4, 3, 2, 0, 0, 0, 0, 0, 0]
    end

    test "a lone half caster uses its own table", %{system: system} do
      assert slots(multiclass(system, "paladin", List.duplicate("paladin", 4))) ==
               [4, 2, 0, 0, 0, 0, 0, 0, 0]
    end

    test "a half caster without Spellcasting yet doesn't make a multiclass caster",
         %{system: system} do
      # paladin 1 / wizard 3: only the wizard casts, so the wizard table at 3
      values = multiclass(system, "paladin", ~w(wizard wizard wizard))
      assert slots(values) == [4, 2, 0, 0, 0, 0, 0, 0, 0]
    end

    test "Pact Magic stays separate from spell slots", %{system: system} do
      values = multiclass(system, "warlock", ~w(warlock wizard))

      assert slots(values) == [2, 0, 0, 0, 0, 0, 0, 0, 0]
      assert node(values, "character_trait", "pact_magic", "slot_count") == 2
    end

    test "each class casts with its own ability", %{system: system} do
      # cleric 1 / wizard 1, Wis +3, Int +2, proficiency bonus +2
      values =
        multiclass(system, "cleric", ~w(wizard), scores: %{"wisdom" => 16, "intelligence" => 14})

      dcs =
        for c <- ~w(cleric wizard), into: %{}, do: {c, node(values, "class", c, "spell_save_dc")}

      assert dcs == %{"cleric" => 13, "wizard" => 12}
    end

    test "the character-wide spellcasting modifier is set only for a single caster",
         %{system: system} do
      scores = %{"wisdom" => 16, "intelligence" => 14}
      modifier = &node(&1, "character_trait", "spellcasting_ability_modifier", "value")

      assert modifier.(multiclass(system, "wizard", [], scores: scores)) == 2
      assert modifier.(multiclass(system, "cleric", ~w(wizard), scores: scores)) == 0
      assert modifier.(multiclass(system, "fighter", ~w(wizard), scores: scores)) == 2
    end

    test "each class prepares up to its own spell level", %{system: system} do
      values = multiclass(system, "cleric", ~w(wizard wizard wizard))
      assert node(values, "class", "cleric", "max_spell_level") == 1
      assert node(values, "class", "wizard", "max_spell_level") == 2
    end
  end

  describe "races" do
    test "every race states its SRD size: Small for halflings and gnomes", %{system: system} do
      sizes =
        Map.new(Characters.root_concept_ids(system.concept_metadata, "race"), fn id ->
          {id, system.concept_metadata[{"race", id}]["size"]}
        end)

      assert sizes == %{
               "dragonborn" => "Medium",
               "dwarf" => "Medium",
               "elf" => "Medium",
               "gnome" => "Small",
               "half_elf" => "Medium",
               "half_orc" => "Medium",
               "halfling" => "Small",
               "human" => "Medium",
               "tiefling" => "Medium"
             }
    end

    test "Elf Keen Senses grants Perception proficiency", %{system: system} do
      values = resolve(system, decisions: [root("race", "elf")])
      assert node(values, "skill", "perception", "modifier") == 2
    end

    test "Half-Orc Menacing grants Intimidation proficiency", %{system: system} do
      values = resolve(system, decisions: [root("race", "half_orc")])
      assert node(values, "skill", "intimidation", "modifier") == 2
    end

    test "Hill Dwarf Dwarven Toughness adds 1 HP per level", %{system: system} do
      hp = &node(&1, "character_trait", "max_hit_points", "points")
      dwarf = [root("race", "dwarf")]

      hill =
        dwarf ++ [%Decision{scope: {"race", "dwarf"}, choice: "subrace", selection: "hill_dwarf"}]

      assert hp.(resolve(system, decisions: hill, level: 5)) -
               hp.(resolve(system, decisions: dwarf, level: 5)) == 5
    end

    test "Half-Elf ability increases and Skill Versatility apply the chosen options",
         %{system: system} do
      scope = {"race", "half_elf"}

      decisions = [
        root("race", "half_elf"),
        %Decision{scope: scope, choice: "ability_increase_1", selection: "strength"},
        %Decision{scope: scope, choice: "ability_increase_2", selection: "wisdom"},
        %Decision{scope: scope, choice: "skill_versatility_1", selection: "stealth"},
        %Decision{scope: scope, choice: "skill_versatility_2", selection: "arcana"}
      ]

      values = resolve(system, decisions: decisions)

      assert node(values, "ability", "strength", "total_score") == 11
      assert node(values, "ability", "wisdom", "total_score") == 11
      assert node(values, "ability", "charisma", "total_score") == 12
      assert node(values, "skill", "stealth", "modifier") == 2
      assert node(values, "skill", "arcana", "modifier") == 2
    end

    test "Dragonborn breath weapon DC and dice, and ancestry resistance", %{system: system} do
      decisions = [
        root("race", "dragonborn"),
        %Decision{scope: {"race", "dragonborn"}, choice: "draconic_ancestry", selection: "red"}
      ]

      values = resolve(system, decisions: decisions, scores: %{"constitution" => 14})
      assert node(values, "race", "dragonborn", "breath_weapon_dc") == 12
      assert node(values, "race", "dragonborn", "breath_weapon_dice") == 2

      for {level, dice} <- [{6, 3}, {11, 4}, {16, 5}] do
        values = resolve(system, decisions: decisions, level: level)
        assert node(values, "race", "dragonborn", "breath_weapon_dice") == dice
      end

      active = Characters.active_concepts(decisions, system.concept_metadata)
      assert MapSet.member?(active, {"draconic_ancestry", "red"})

      assert system.concept_metadata[{"draconic_ancestry", "red"}]["damage_resistances"] ==
               ["fire"]
    end
  end

  describe "alignment" do
    @alignments ~w(chaotic_evil chaotic_good chaotic_neutral lawful_evil lawful_good
                   lawful_neutral neutral neutral_evil neutral_good)

    test "a new character chooses one of the nine alignments, never unaligned",
         %{system: system} do
      assert "alignment" in Enum.map(system.module.character_building_choices, & &1.concept_type)

      assert Enum.sort(Characters.root_concept_ids(system.concept_metadata, "alignment")) ==
               @alignments
    end

    test "a random character gets an alignment", %{system: system} do
      decisions = Characters.random_decisions(system)

      assert [%Decision{selection: alignment}] =
               Enum.filter(decisions, &(&1.scope == nil and &1.choice == "alignment"))

      assert alignment in @alignments
    end
  end

  describe "Acolyte suggested characteristics" do
    setup do
      {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
    end

    test "has the SRD's d8 personality trait and d6 ideal, bond and flaw tables",
         %{system: system} do
      for {table, size} <- [
            {"acolyte_personality_trait", 8},
            {"acolyte_ideal", 6},
            {"acolyte_bond", 6},
            {"acolyte_flaw", 6}
          ] do
        assert {:ok, rows} = Characters.table_rows(system, table)
        assert Enum.map(rows, & &1.roll) == Enum.to_list(1..size)
      end

      assert {:ok, [%{entry: {:text, "Tradition." <> _}} | _]} =
               Characters.table_rows(system, "acolyte_ideal")
    end

    test "a random acolyte gets two personality traits, an ideal, a bond and a flaw",
         %{system: system} do
      decisions =
        Stream.repeatedly(fn -> Characters.random_decisions(system) end)
        |> Enum.find(&Enum.any?(&1, fn d -> d.selection == "acolyte" end))

      characteristics =
        decisions
        |> Enum.filter(&(&1.scope == {"background", "acolyte"} and is_binary(&1.text)))
        |> Enum.map(& &1.choice)
        |> Enum.sort()

      assert characteristics == ~w(bond flaw ideal personality_trait_1 personality_trait_2)
    end

    test "the player may write their own bond", %{system: system} do
      character =
        Character.gen_character!(system, [
          %Decision{scope: nil, choice: "background", selection: "acolyte"}
        ])

      assert {:ok, character, _} =
               Characters.resolve_table_choice(
                 system,
                 character,
                 {"background", "acolyte"},
                 "bond",
                 {:text, "I protect my little brother."}
               )

      assert List.last(character.decisions).text == "I protect my little brother."
    end
  end

  describe "creatures" do
    # Values each stat block states, from "Appendix: Miscellaneous Creatures"
    # and the "Monsters" section (drow, kobold).
    @stat_blocks %{
      "mastiff" => %{
        scores: [13, 14, 12, 3, 12, 7],
        ac: 12,
        hp: 5,
        speed: 40,
        proficiency_bonus: 2,
        passive_perception: 13,
        darkvision: 0,
        skills: %{"perception" => 3}
      },
      "riding_horse" => %{
        scores: [16, 10, 12, 2, 11, 7],
        ac: 10,
        hp: 13,
        speed: 60,
        proficiency_bonus: 2,
        passive_perception: 10,
        darkvision: 0,
        skills: %{}
      },
      "wolf" => %{
        scores: [12, 15, 12, 3, 12, 6],
        ac: 13,
        hp: 11,
        speed: 40,
        proficiency_bonus: 2,
        passive_perception: 13,
        darkvision: 0,
        skills: %{"perception" => 3, "stealth" => 4}
      },
      "brown_bear" => %{
        scores: [19, 10, 16, 2, 13, 7],
        ac: 11,
        hp: 34,
        speed: 40,
        proficiency_bonus: 2,
        passive_perception: 13,
        darkvision: 0,
        skills: %{"perception" => 3}
      },
      "mammoth" => %{
        scores: [24, 9, 21, 3, 11, 6],
        ac: 13,
        hp: 126,
        speed: 40,
        proficiency_bonus: 3,
        passive_perception: 10,
        darkvision: 0,
        skills: %{}
      },
      "drow" => %{
        scores: [10, 14, 10, 11, 11, 12],
        ac: 15,
        hp: 13,
        speed: 30,
        proficiency_bonus: 2,
        passive_perception: 12,
        darkvision: 120,
        skills: %{"perception" => 2, "stealth" => 4}
      },
      "kobold" => %{
        scores: [7, 15, 9, 8, 7, 8],
        ac: 12,
        hp: 5,
        speed: 30,
        proficiency_bonus: 2,
        passive_perception: 8,
        darkvision: 60,
        skills: %{}
      }
    }

    # Proficiency Bonus by Challenge Rating.
    @proficiency_by_challenge [
      {0..4, 2},
      {5..8, 3},
      {9..12, 4},
      {13..16, 5},
      {17..20, 6},
      {21..24, 7},
      {25..28, 8},
      {29..30, 9}
    ]

    defp creature_values(system, id) do
      {:ok, creature} = Characters.instantiate(system, "creature", id)
      {_effects, values} = Characters.resolved_state!(system, creature)
      values
    end

    # The stat-block values of a resolved creature, in @stat_blocks' shape.
    defp stat_block(values, skills) do
      trait = &node(values, "character_trait", &1, &2)

      %{
        scores: Enum.map(@abilities, &node(values, "ability", &1, "total_score")),
        ac: ac(values),
        hp: trait.("max_hit_points", "points"),
        speed: trait.("speed", "amount"),
        proficiency_bonus: trait.("proficiency_bonus", "bonus"),
        passive_perception: trait.("passive_perception", "score"),
        darkvision: trait.("darkvision", "range"),
        skills: Map.new(skills, &{&1, node(values, "skill", &1, "modifier")})
      }
    end

    for {id, block} <- @stat_blocks do
      test "#{id} computes its stat block", %{system: system} do
        block = unquote(Macro.escape(block))
        values = creature_values(system, unquote(id))

        assert stat_block(values, Map.keys(block.skills)) == block
      end
    end

    test "every creature instantiates without rolling and evaluates", %{system: system} do
      ids = for {{"creature", id}, _meta} <- system.concept_metadata, do: id
      assert Enum.sort(ids) == @stat_blocks |> Map.keys() |> Enum.sort()

      for id <- ids do
        {:ok, first} = Characters.instantiate(system, "creature", id)
        {:ok, second} = Characters.instantiate(system, "creature", id)
        assert first.generated_values == second.generated_values
        assert {_effects, %{}} = Characters.resolved_state!(system, first)
      end
    end

    test "each challenge rating gives the SRD's proficiency bonus", %{system: system} do
      {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

      for {{"challenge_rating", id}, meta} <- system.concept_metadata do
        # Fractional ratings (1/8, 1/4, 1/2) are all below 1.
        challenge =
          if String.contains?(meta["name"], "/"), do: 0, else: String.to_integer(meta["name"])

        {_range, expected} =
          Enum.find(@proficiency_by_challenge, fn {range, _} -> challenge in range end)

        rated = %{wolf | decisions: [root("creature", "wolf"), root("challenge_rating", id)]}
        {_effects, values} = Characters.resolved_state!(system, rated)

        assert node(values, "character_trait", "proficiency_bonus", "bonus") == expected,
               "challenge #{meta["name"]}"
      end
    end

    test "a drow is an elf without the elf's mechanics", %{system: system} do
      {:ok, drow} = Characters.instantiate(system, "creature", "drow")

      assert Characters.attributed_concepts(system, drow) == MapSet.new([{"race", "elf"}])
      refute MapSet.member?(Characters.active_concepts(system, drow), {"race", "elf"})
    end

    test "a kobold's race is kept from player characters", %{system: system} do
      {:ok, kobold} = Characters.instantiate(system, "creature", "kobold")

      assert MapSet.member?(Characters.active_concepts(system, kobold), {"race", "kobold"})
      refute "kobold" in Characters.root_concept_ids(system.concept_metadata, "race")
    end

    test "a druid holds a wolf Wild Shape form through save and load", %{system: system} do
      {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")
      wolf = %{wolf | resource_usage: %{"hit_points" => %{used: 3, temporary: 0}}}
      druid = character(system, decisions: [root("class", "druid")], level: 2)
      druid = %{druid | linked_characters: %{"wild_shape" => wolf}}

      restored = druid |> Character.to_json_map() |> Jason.encode!() |> Character.from_json!()
      form = restored.linked_characters["wild_shape"]

      assert form == wolf
      assert {_effects, values} = Characters.resolved_state!(system, form)
      assert node(values, "character_trait", "max_hit_points", "points") == 11
    end
  end
end
