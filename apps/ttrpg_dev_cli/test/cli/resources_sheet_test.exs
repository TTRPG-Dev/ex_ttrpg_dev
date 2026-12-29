defmodule ExTTRPGDev.CLI.ResourcesSheetTest do
  # The sheet's resources section and the `characters.resources` listing
  # (#359).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.{ResourcesSheet, Server}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "resources-sheet-human-fighter"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  # A first-level human fighter with every ability at 14: 12 hit points
  # (10 + Con +2) and one d10 Hit Die.
  setup do
    system = RuleSystems.load_system!("dnd_5e_srd")

    decisions = [
      %Decision{scope: nil, choice: "class", selection: "fighter"},
      %Decision{scope: nil, choice: "race", selection: "human"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    character = %{
      character
      | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14}),
        resource_usage: %{"hit_points" => %{used: 5, temporary: 3}},
        metadata: %{character.metadata | slug: @slug}
    }

    Characters.save_character!(character, true)
    on_exit(fn -> Characters.delete_character(@slug) end)
    :ok
  end

  describe "the sheet" do
    test "lists the resources the character has, with current, max, temporary and unlimited" do
      %{status: "ok", data: sheet} = run(%{"command" => "characters.show", "character" => @slug})

      assert sheet.resources == [
               %{
                 id: "death_save_failures",
                 name: "Death Save Failures",
                 current: 3,
                 max: 3,
                 temporary: nil,
                 unlimited: false
               },
               %{
                 id: "death_save_successes",
                 name: "Death Save Successes",
                 current: 3,
                 max: 3,
                 temporary: nil,
                 unlimited: false
               },
               %{
                 id: "hit_dice_d10",
                 name: "Hit Dice (d10)",
                 current: 1,
                 max: 1,
                 temporary: nil,
                 unlimited: false
               },
               %{
                 id: "hit_points",
                 name: "Hit Points",
                 current: 7,
                 max: 12,
                 temporary: 3,
                 unlimited: false
               },
               %{
                 id: "second_wind",
                 name: "Second Wind",
                 current: 1,
                 max: 1,
                 temporary: nil,
                 unlimited: false
               }
             ]
    end

    test "leaves hidden resources and ones with a max of 0 out" do
      %{status: "ok", data: sheet} = run(%{"command" => "characters.show", "character" => @slug})
      ids = Enum.map(sheet.resources, & &1.id)

      refute "hit_die_regains" in ids
      refute "hit_dice_d6" in ids
      refute "infernal_legacy_darkness" in ids
    end

    test "no longer lists resources as a concept type of raw nodes" do
      %{status: "ok", data: sheet} = run(%{"command" => "characters.show", "character" => @slug})

      refute Enum.any?(sheet.concept_types, &(&1.id == "resource"))
    end
  end

  describe "characters.resources" do
    test "lists resources as the sheet does, and every action" do
      %{status: "ok", data: sheet} = run(%{"command" => "characters.show", "character" => @slug})

      %{status: "ok", data: data} =
        run(%{"command" => "characters.resources", "character" => @slug})

      assert data.resources == sheet.resources

      by_id = Map.new(data.actions, &{&1.id, &1})

      assert by_id["spend_hit_die_d10"] == %{
               id: "spend_hit_die_d10",
               name: "Spend a Hit Die (d10)",
               available: true,
               during: [%{id: "short_rest", name: "Short Rest"}],
               error: nil
             }

      # Not at 0 hit points.

      assert by_id["death_save"] == %{
               id: "death_save",
               name: "Death Saving Throw",
               available: false,
               during: nil,
               error: nil
             }
    end

    test "leaves out actions that spend or restore a resource the character has none of" do
      %{status: "ok", data: data} =
        run(%{"command" => "characters.resources", "character" => @slug})

      ids = Enum.map(data.actions, & &1.id)

      # A fighter's Hit Dice are d10s: no d6, d8 or d12 to spend or regain.
      assert "spend_hit_die_d10" in ids and "regain_hit_die_d10" in ids
      refute "spend_hit_die_d6" in ids
      refute "regain_hit_die_d12" in ids
    end

    test "keeps an action adding to a temporary pool the character has none of" do
      system = RuleSystems.load_system!("dnd_5e_srd")

      # A 6th-level human sorcerer: 6 sorcery points and no slots above
      # 3rd level. Flexible Casting creates either anyway: a 4th-level
      # slot costs 6 points, a 5th-level one 7 (listed, unavailable).
      sorcerer = %{
        Character.gen_character!(system)
        | generated_values:
            Map.new(
              ~w(strength dexterity constitution intelligence wisdom charisma),
              &{{"ability", &1, "base_score"}, 14}
            ),
          decisions: [
            %Decision{scope: nil, choice: "race", selection: "human"},
            %Decision{scope: nil, choice: "class", selection: "sorcerer"}
          ],
          effects: [
            %Effect{target: {"character_trait", "experience_points", "total"}, value: 14_000}
          ],
          level_classes: List.duplicate("sorcerer", 5)
      }

      by_id = system |> ResourcesSheet.actions(sorcerer) |> Map.new(&{&1.id, &1})

      assert %{available: true} = by_id["create_spell_slot_4"]
      assert %{available: false} = by_id["create_spell_slot_5"]
      # A plain restore still needs the resource held: a sorcerer has
      # d6 Hit Dice, none of d10.
      refute Map.has_key?(by_id, "regain_hit_die_d10")
    end

    test "a resource the character has unlimited uses of is listed, max 0 or not" do
      system = RuleSystems.load_system!("dnd_5e_srd")

      # An 11th-level human barbarian: Relentless Rage (max 0) is
      # unlimited, rages aren't yet.
      barbarian = %{
        Character.gen_character!(system)
        | generated_values:
            Map.new(
              ~w(strength dexterity constitution intelligence wisdom charisma),
              &{{"ability", &1, "base_score"}, 14}
            ),
          decisions: [
            %Decision{scope: nil, choice: "race", selection: "human"},
            %Decision{scope: nil, choice: "class", selection: "barbarian"}
          ],
          effects: [
            %Effect{target: {"character_trait", "experience_points", "total"}, value: 85_000}
          ],
          level_classes: List.duplicate("barbarian", 10)
      }

      by_id = system |> ResourcesSheet.resources(barbarian) |> Map.new(&{&1.id, &1})

      assert %{max: 0, unlimited: true} = by_id["relentless_rage"]
      assert %{max: 4, unlimited: false} = by_id["rages"]
    end

    test "an unknown character is an error" do
      assert %{status: "error"} =
               run(%{"command" => "characters.resources", "character" => "no-such-character"})
    end
  end
end
