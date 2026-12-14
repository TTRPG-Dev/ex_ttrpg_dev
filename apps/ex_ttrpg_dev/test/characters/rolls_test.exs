defmodule ExTTRPGDevTest.Characters.Rolls do
  use ExUnit.Case, async: true
  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.RuleSystem.{Dice, Graph, Node}
  alias ExTTRPGDev.RuleSystems

  describe "roll!/4" do
    setup do
      system = RuleSystems.load_system!("dnd_5e_srd")
      attrs = ~w[strength dexterity constitution wisdom intelligence charisma]
      generated = Map.new(attrs, &{{"ability", &1, "base_score"}, 10})

      character = %Character{
        name: "Test Character",
        generated_values: generated,
        effects: [],
        decisions: [],
        metadata: %ExTTRPGDev.Characters.Metadata{
          slug: "test_roll_char",
          rule_system: "dnd_5e_srd"
        }
      }

      {:ok, system: system, character: character}
    end

    test "returns a valid result for a known concept", %{system: system, character: character} do
      result = Characters.roll!(system, character, "skill_check", "acrobatics")

      assert Enum.sum(result.rolls) in 1..20
      assert result.bonus == 0
      assert result.total == Enum.sum(result.rolls) + result.bonus
      assert result.roll_id == "skill_check"
      assert result.type_id == "skill"
      assert result.concept_id == "acrobatics"
      assert result.dice == "1d20"
    end

    test "raises for an unknown roll", %{system: system, character: character} do
      assert_raise RuntimeError, ~r/No roll "skill" defined/, fn ->
        Characters.roll!(system, character, "skill", "acrobatics")
      end
    end

    test "raises for an unknown concept", %{system: system, character: character} do
      assert_raise RuntimeError, ~r/is not one/, fn ->
        Characters.roll!(system, character, "skill_check", "not_a_real_skill")
      end
    end

    test "raises for a concept of another type than the roll targets", %{
      system: system,
      character: character
    } do
      assert_raise RuntimeError, ~r/targets skill concepts/, fn ->
        Characters.roll!(system, character, "skill_check", "strength")
      end
    end
  end

  describe "roll!/4 with dice-valued nodes" do
    # The SRD system plus a "feature" type whose damage nodes are dice: one
    # computed with dice() from the character's level, one from a mapping,
    # rolled by a roll definition that takes its dice from `dice_field`.
    setup do
      base = RuleSystems.load_system!("dnd_5e_srd")

      nodes =
        Map.merge(base.nodes, %{
          {"feature", "sneak_attack", "damage"} => %Node{
            type: :formula,
            formula: "dice(ceil(character_trait('character_level').level / 2), 6)"
          },
          {"feature", "martial_arts", "damage"} => %Node{
            type: :mapping,
            input: "character_trait('character_level').level",
            steps: [[1, Dice.parse!("1d4")], [5, Dice.parse!("1d6")]]
          },
          {"feature", "martial_arts", "bonus"} => %Node{
            type: :formula,
            formula: "ability('dexterity').modifier"
          }
        })

      concept_metadata =
        Map.merge(base.concept_metadata, %{
          {"feature", "sneak_attack"} => %{"name" => "Sneak Attack"},
          {"feature", "martial_arts"} => %{"name" => "Martial Arts"},
          {"roll", "feature_damage"} => %{
            "target_type" => "feature",
            "dice_field" => "damage"
          }
        })

      {:ok, built} =
        Graph.build(%{
          module: base.module,
          nodes: nodes,
          effects: base.effects,
          rolling_methods: base.rolling_methods,
          concept_metadata: concept_metadata,
          inventory_rules: base.inventory_rules
        })

      system = %{base | graph: built.graph, nodes: nodes, concept_metadata: concept_metadata}

      generated =
        ~w[strength dexterity constitution wisdom intelligence charisma]
        |> Map.new(&{{"ability", &1, "base_score"}, 14})

      character = %Character{
        name: "Test Character",
        generated_values: generated,
        effects: [],
        decisions: [],
        metadata: %ExTTRPGDev.Characters.Metadata{
          slug: "test_dice_roll_char",
          rule_system: "dnd_5e_srd"
        }
      }

      {:ok, system: system, character: character}
    end

    defp put_roll(system, roll_meta) do
      put_in(system.concept_metadata[{"roll", "feature_damage"}], roll_meta)
    end

    test "rolls a dice() formula node", %{system: system, character: character} do
      result = Characters.roll!(system, character, "feature_damage", "sneak_attack")

      assert result.dice == "1d6"
      assert [die] = result.rolls
      assert die in 1..6
      assert result.bonus == 0
      assert result.total == die
    end

    test "rolls a dice-valued mapping node with an optional bonus", %{
      system: system,
      character: character
    } do
      system =
        put_roll(system, %{
          "target_type" => "feature",
          "dice_field" => "damage",
          "bonus_field" => "bonus"
        })

      result = Characters.roll!(system, character, "feature_damage", "martial_arts")

      assert result.dice == "1d4"
      assert result.bonus == 2
      assert result.total == Enum.sum(result.rolls) + 2
    end

    test "a non-integer bonus is added as before", %{system: system, character: character} do
      nodes =
        Map.put(system.nodes, {"feature", "martial_arts", "bonus"}, %Node{
          type: :formula,
          formula: "5 / 2"
        })

      system =
        %{system | nodes: nodes}
        |> put_roll(%{
          "target_type" => "feature",
          "dice" => "1d1",
          "bonus_field" => "bonus"
        })

      result = Characters.roll!(system, character, "feature_damage", "martial_arts")

      assert result.bonus == 2.5
      assert result.total == 3.5
    end

    test "rolls a mixed pool and groups its rolls by term", %{
      system: system,
      character: character
    } do
      system = put_roll(system, %{"target_type" => "feature", "dice" => "2d1+1d4+3"})

      result = Characters.roll!(system, character, "feature_damage", "sneak_attack")

      assert result.dice == "2d1+1d4+3"
      assert [%{dice: "2d1", rolls: [1, 1]}, %{dice: "1d4", rolls: [d4]}] = result.rolls_by_term
      assert result.rolls == [1, 1, d4]
      assert result.total == 5 + d4
    end

    test "static dice accept full notation", %{system: system, character: character} do
      system = put_roll(system, %{"target_type" => "feature", "dice" => "2d1+3"})

      result = Characters.roll!(system, character, "feature_damage", "sneak_attack")

      assert result.dice == "2d1+3"
      assert result.rolls == [1, 1]
      assert result.total == 5
    end

    test "raises on a misconfigured roll definition", %{system: system, character: character} do
      cases = [
        {%{"target_type" => "feature"}, ~r/neither "dice" nor "dice_field"/},
        {%{"target_type" => "feature", "dice" => "1d6", "dice_field" => "damage"},
         ~r/both "dice" and "dice_field"/},
        {%{"target_type" => "feature", "dice" => "lots"}, ~r/invalid dice notation/},
        {%{"target_type" => "feature", "dice_field" => "missing"}, ~r/does not have/},
        {%{"target_type" => "feature", "dice_field" => "damage", "bonus_field" => "damage"},
         ~r/rather than a number/}
      ]

      for {roll_meta, message} <- cases do
        assert_raise RuntimeError, message, fn ->
          Characters.roll!(
            put_roll(system, roll_meta),
            character,
            "feature_damage",
            "martial_arts"
          )
        end
      end
    end

    test "raises when a dice_field node isn't dice", %{system: system, character: character} do
      system =
        put_roll(system, %{"target_type" => "feature", "dice_field" => "bonus"})

      assert_raise RuntimeError, ~r/resolved to 2 rather than dice/, fn ->
        Characters.roll!(system, character, "feature_damage", "martial_arts")
      end
    end
  end

  describe "roll!/4 criticals" do
    alias ExTTRPGDevTest.RollsFixture

    setup do
      {:ok, system: RollsFixture.system!(), character: RollsFixture.character()}
    end

    test "a roll with a crit range reports whether its natural face is in it", %{
      system: system,
      character: character
    } do
      for _ <- 1..50 do
        %{rolls: [natural], critical: critical, bonus: 2} =
          Characters.roll!(system, character, "attack", "dagger")

        assert critical == natural >= 20
      end
    end

    test "the whole range counts", %{system: system, character: character} do
      system = put_in(system.concept_metadata[{"roll", "attack"}]["crit_range"], 1)

      assert %{critical: true} = Characters.roll!(system, character, "attack", "dagger")
    end

    test "a roll without one reports none", %{system: system, character: character} do
      assert %{critical: nil, rolls: [_, _]} =
               Characters.roll!(system, character, "damage", "dagger")
    end
  end

  describe "roll!/4 with dice from metadata" do
    alias ExTTRPGDevTest.RollsFixture

    setup do
      {:ok, system: RollsFixture.system!(), character: RollsFixture.character()}
    end

    test "typed entries are rolled as parts, which add up to the dice total", %{
      system: system,
      character: character
    } do
      result = Characters.roll!(system, character, "typed_damage", "dagger")

      assert result.dice == "1d4+1d6"
      assert result.bonus == 2

      assert [
               %{dice: "1d4", type: "piercing", rolls: [d4], total: d4},
               %{dice: "1d6", type: "fire", rolls: [d6], total: d6}
             ] = result.parts

      assert d4 in 1..4 and d6 in 1..6
      assert result.rolls == [d4, d6]
      assert [%{dice: "1d4"}, %{dice: "1d6"}] = result.rolls_by_term
      assert result.total == d4 + d6 + 2
    end

    test "dice notation is one untyped part", %{system: system, character: character} do
      assert %{dice: "1d8", parts: [%{dice: "1d8", type: nil, rolls: [_]}], bonus: 0} =
               Characters.roll!(system, character, "versatile", "dagger")
    end

    test "fixed dice are one untyped part too", %{system: system, character: character} do
      assert %{parts: [%{dice: "2d6", type: nil, rolls: [_, _]}]} =
               Characters.roll!(system, character, "damage", "dagger")
    end

    test "critical: true rolls every part's dice twice over, the bonus once", %{
      system: system,
      character: character
    } do
      result = Characters.roll!(system, character, "typed_damage", "dagger", critical: true)

      assert result.critical == true
      assert result.dice == "2d4+2d6"

      assert [
               %{dice: "2d4", type: "piercing", rolls: [_, _]},
               %{dice: "2d6", type: "fire", rolls: [_, _]}
             ] = result.parts

      assert result.total == Enum.sum(result.rolls) + 2
    end

    test "a whole number is a flat part, with no dice to roll", %{
      system: system,
      character: character
    } do
      result = Characters.roll!(system, character, "flat_damage", "dagger")

      assert result.dice == "1+1d6"

      assert [
               %{dice: "1", type: "piercing", rolls: [], total: 1},
               %{dice: "1d6", type: "fire", rolls: [d6], total: d6}
             ] = result.parts

      assert result.rolls == [d6]
      assert result.total == 1 + d6 + 2
    end

    test "critical: true leaves a flat part as it is", %{system: system, character: character} do
      result = Characters.roll!(system, character, "flat_damage", "dagger", critical: true)

      assert result.dice == "1+2d6"
      assert [%{dice: "1", total: 1, rolls: []}, %{dice: "2d6", rolls: [_, _]}] = result.parts
      assert result.total == 1 + Enum.sum(result.rolls) + 2
    end

    test "critical: false rolls as usual and reports it", %{
      system: system,
      character: character
    } do
      assert %{critical: false, dice: "1d4+1d6"} =
               Characters.roll!(system, character, "typed_damage", "dagger", critical: false)

      assert %{critical: nil} = Characters.roll!(system, character, "typed_damage", "dagger")
    end

    test "critical: is refused for a roll with a crit range, or a non-boolean", %{
      system: system,
      character: character
    } do
      assert_raise ArgumentError, ~r/decides its own critical/, fn ->
        Characters.roll!(system, character, "attack", "dagger", critical: true)
      end

      assert_raise ArgumentError, ~r/must be true or false/, fn ->
        Characters.roll!(system, character, "typed_damage", "dagger", critical: "yes")
      end
    end

    test "raises on metadata that isn't dice", %{system: system, character: character} do
      for {damages, message} <- [
            {[%{"type" => "fire"}], ~r/whose entry .* has no "dice"/},
            {[%{"dice" => "lots", "type" => "fire"}], ~r/resolved to "lots" rather than dice/},
            {-1, ~r/resolved to -1 rather than dice/},
            {[%{"dice" => "-1", "type" => "fire"}], ~r/resolved to "-1" rather than dice/}
          ] do
        system = put_in(system.concept_metadata[{"weapon", "dagger"}]["damages"], damages)

        assert_raise RuntimeError, message, fn ->
          Characters.roll!(system, character, "typed_damage", "dagger")
        end
      end
    end
  end

  describe "roll!/4 with roll modifiers" do
    alias ExTTRPGDev.Characters.InventoryItem
    alias ExTTRPGDev.RuleSystem.Effect
    alias ExTTRPGDevTest.{ClassLevelsFixture, RollsFixture}

    # The fixture with a "tester" background declaring `entries` (inline
    # TOML tables), and the dagger declaring `dagger_entries`.
    defp system_with(entries, dagger_entries \\ []) do
      {:ok, data} =
        RollsFixture.load_modified(fn dir ->
          RollsFixture.append(dir, "concepts/core.toml", """
          [background.tester]
          name = "Tester"
          roll_modifiers = [#{Enum.join(entries, ", ")}]

          [background.bystander]
          name = "Bystander"
          roll_modifiers = [{roll = "*", kind = "advantage"}]
          """)

          unless dagger_entries == [] do
            ClassLevelsFixture.replace_in(
              dir,
              "concepts/core.toml",
              ~s|[weapon.dagger]\nname = "Dagger"\n|,
              ~s|[weapon.dagger]\nname = "Dagger"\nroll_modifiers = [#{Enum.join(dagger_entries, ", ")}]\n|
            )
          end
        end)

      ClassLevelsFixture.build_system!(data)
    end

    defp tester(fields \\ []) do
      RollsFixture.character(
        [
          decisions: [
            %ExTTRPGDev.Characters.Decision{scope: nil, choice: "background", selection: "tester"}
          ]
        ] ++ fields
      )
    end

    defp roll(system, character \\ tester(), roll_id \\ "check", concept_id \\ "stealth"),
      do: Characters.roll!(system, character, roll_id, concept_id)

    test "without modifiers, a roll is made once and reports none" do
      result = roll(system_with([]))

      assert %{mode: :normal, dropped: nil, rerolls: [], modifiers: [], situational: []} = result
      assert result.total == Enum.sum(result.rolls) + result.bonus
    end

    test "advantage keeps the higher of two rolls, disadvantage the lower" do
      for _ <- 1..20 do
        adv = roll(system_with([~s|{roll = "check", kind = "advantage"}|]))
        assert %{mode: :advantage, dropped: %{rolls: [_], total: dropped}} = adv
        assert adv.total >= dropped

        dis = roll(system_with([~s|{roll = "check", kind = "disadvantage"}|]))
        assert %{mode: :disadvantage, dropped: %{total: dropped}} = dis
        assert dis.total <= dropped
      end
    end

    test "any advantage and any disadvantage cancel out to one roll" do
      system =
        system_with([
          ~s|{roll = "check", kind = "advantage"}|,
          ~s|{roll = "*", kind = "advantage"}|,
          ~s|{roll = "check", kind = "disadvantage"}|
        ])

      assert %{mode: :normal, dropped: nil, modifiers: modifiers} = roll(system)
      assert length(modifiers) == 3
    end

    test "reroll_below rerolls each low die once, and the new face stands" do
      result = roll(system_with([~s|{roll = "check", kind = "reroll_below", value = 21}|]))

      assert [%{from: from, to: to}] = result.rerolls
      assert from in 1..20
      assert result.rolls == [to]
    end

    test "the highest reroll_below and minimum_die values apply" do
      system =
        system_with([
          ~s|{roll = "check", kind = "minimum_die", value = 5}|,
          ~s|{roll = "check", kind = "minimum_die", value = 20}|,
          ~s|{roll = "check", kind = "reroll_below", value = 1}|
        ])

      assert %{rolls: [20], rerolls: []} = roll(system)
    end

    test "minimum_die counts a low die as the value, keeping its natural face for criticals" do
      system =
        system_with([
          ~s|{roll = "attack", kind = "minimum_die", value = 20}|,
          ~s|{roll = "attack", kind = "crit_range", value = 20}|
        ])

      results = for _ <- 1..30, do: Characters.roll!(system, tester(), "attack", "dagger")

      assert Enum.all?(results, &(&1.rolls == [20]))
      # Every face counts as 20, but only a natural 20 is a critical.
      assert Enum.any?(results, &(&1.critical == false))
    end

    test "the lowest crit_range applies, and only to rolls with one" do
      system =
        system_with([
          ~s|{roll = "*", kind = "crit_range", value = 1}|,
          ~s|{roll = "attack", kind = "crit_range", value = 19}|
        ])

      assert %{critical: true} = Characters.roll!(system, tester(), "attack", "dagger")

      assert %{critical: nil, modifiers: []} =
               Characters.roll!(system, tester(), "damage", "dagger")
    end

    test "a crit_range modifier never raises the roll's own" do
      system = system_with([~s|{roll = "attack", kind = "crit_range", value = 20}|])
      system = put_in(system.concept_metadata[{"roll", "attack"}]["crit_range"], 1)

      assert %{critical: true} = Characters.roll!(system, tester(), "attack", "dagger")
    end

    test "modifiers apply to every part's dice, and the dropped roll has its parts" do
      system =
        system_with([
          ~s|{roll = "typed_damage", kind = "minimum_die", value = 4}|,
          ~s|{roll = "typed_damage", kind = "advantage"}|
        ])

      result = roll(system, tester(), "typed_damage", "dagger")

      assert [%{type: "piercing", rolls: [4]}, %{type: "fire", rolls: [d6]}] = result.parts
      assert d6 >= 4
      assert [%{type: "piercing", rolls: [4]}, %{type: "fire"}] = result.dropped.parts
    end

    test "a critical rolls dice modifiers' dice twice over too" do
      system = system_with([~s|{roll = "typed_damage", kind = "bonus_dice", value = "1d1"}|])

      result =
        Characters.roll!(system, tester(), "typed_damage", "dagger", critical: true)

      assert [%{dice: "2d1", rolls: [1, 1], total: 2}] = result.extra_dice
      assert result.total == Enum.sum(result.rolls) + result.bonus + 2
    end

    test "a situational modifier is reported, not applied" do
      system =
        system_with([~s|{roll = "check", kind = "advantage", situation = "in the dark"}|])

      assert %{mode: :normal, modifiers: [], situational: [situational]} = roll(system)

      assert situational == %{
               kind: "advantage",
               value: nil,
               source: {"background", "tester"},
               situation: "in the dark"
             }
    end

    test "bonus_dice adds its dice to the total, penalty_dice takes them away" do
      system =
        system_with([
          ~s|{roll = "check", kind = "bonus_dice", value = "1d4"}|,
          ~s|{roll = "check", kind = "penalty_dice", value = "2d1"}|
        ])

      source = {"background", "tester"}

      for _ <- 1..20 do
        %{rolls: [d20], bonus: bonus} = result = roll(system)

        assert %{
                 total: total,
                 extra_dice: [
                   %{kind: "bonus_dice", dice: "1d4", rolls: [d4], total: d4, source: ^source},
                   %{kind: "penalty_dice", dice: "2d1", rolls: [1, 1], total: -2, source: ^source}
                 ]
               } = result

        assert {d4 in 1..4, total} == {true, d20 + bonus + d4 - 2}
      end
    end

    test "extra dice are rolled once, added to the kept and the dropped roll alike" do
      system =
        system_with([
          ~s|{roll = "check", kind = "advantage"}|,
          ~s|{roll = "check", kind = "bonus_dice", value = "3d1"}|
        ])

      %{rolls: [kept], dropped: %{rolls: [other]}, bonus: bonus} = result = roll(system)

      assert %{total: total, dropped: %{total: dropped}, extra_dice: [%{total: 3}]} = result
      assert {total, dropped} == {kept + bonus + 3, other + bonus + 3}
    end

    test "rerolls and minimums don't touch extra dice, which never make a critical" do
      system =
        system_with([
          ~s|{roll = "attack", kind = "minimum_die", value = 2}|,
          ~s|{roll = "attack", kind = "reroll_below", value = 2}|,
          ~s|{roll = "attack", kind = "bonus_dice", value = "1d1"}|
        ])

      for _ <- 1..30 do
        result = Characters.roll!(system, tester(), "attack", "dagger")
        assert [%{rolls: [1], total: 1}] = result.extra_dice
        assert result.critical == (result.rolls == [20])
      end
    end

    test "without dice modifiers there are no extra dice" do
      assert %{extra_dice: []} = roll(system_with([]))
    end

    test "a situational dice modifier is reported, not rolled" do
      system =
        system_with([
          ~s|{roll = "check", kind = "bonus_dice", value = "1d4", situation = "once"}|
        ])

      assert %{extra_dice: [], situational: [%{kind: "bonus_dice", value: "1d4"}]} =
               roll(system)
    end

    test "applied modifiers are reported with their source" do
      system = system_with([~s|{roll = "check", kind = "reroll_below", value = 2}|])

      assert %{modifiers: [%{kind: "reroll_below", value: 2, source: {"background", "tester"}}]} =
               roll(system)
    end

    test "only the rolls and targets a modifier names are affected" do
      system =
        system_with([
          ~s|{roll = "check", kind = "advantage", target = "stealth"}|,
          ~s|{roll = ["attack"], kind = "disadvantage"}|
        ])

      assert %{mode: :advantage} = roll(system, tester(), "check", "stealth")
      assert %{mode: :normal} = roll(system, tester(), "check", "climbing")
      assert %{mode: :disadvantage} = roll(system, tester(), "attack", "dagger")
      assert %{mode: :normal} = roll(system, tester(), "damage", "dagger")
    end

    test "a concept the character doesn't have contributes nothing" do
      system = system_with([])
      character = RollsFixture.character()

      assert %{mode: :normal, modifiers: []} = roll(system, character)
    end

    test "when gates a modifier on the character" do
      system =
        system_with([
          ~s|{roll = "check", kind = "advantage", when = "ability('dexterity').score >= 15"}|
        ])

      assert %{mode: :normal} = roll(system)

      dexterous = tester(generated_values: %{{"ability", "dexterity", "score"} => 16})
      assert %{mode: :advantage} = roll(system, dexterous)
    end

    test "target_when gates a modifier on the concept rolled for" do
      system =
        system_with([
          ~s|{roll = "check", kind = "minimum_die", value = 20, target_when = "skill(target).proficiency >= 1"}|
        ])

      proficient =
        tester(effects: [%Effect{target: {"skill", "stealth", "proficiency"}, value: 1}])

      assert %{rolls: [20]} = roll(system, proficient, "check", "stealth")
      assert %{modifiers: []} = roll(system, proficient, "check", "climbing")
    end

    test "an inventory item's modifiers apply, gated on its fields" do
      system =
        system_with([], [
          ~s|{roll = "check", kind = "disadvantage", target = "stealth", when = "item.equipped"}|
        ])

      carried = fn equipped ->
        tester(
          inventory: [
            %InventoryItem{
              concept_type: "weapon",
              concept_id: "dagger",
              fields: %{"equipped" => equipped}
            }
          ]
        )
      end

      assert %{mode: :disadvantage, modifiers: [%{source: {"weapon", "dagger"}}]} =
               roll(system, carried.(true))

      assert %{mode: :normal} = roll(system, carried.(false))
      assert %{mode: :normal} = roll(system, tester())
    end

    test "a gate that isn't a condition raises" do
      system = system_with([~s|{roll = "check", kind = "advantage", when = "dice(1, 4)"}|])

      assert_raise RuntimeError,
                   ~r/"advantage" of background\('tester'\) couldn't be checked/,
                   fn ->
                     roll(system)
                   end
    end
  end
end
