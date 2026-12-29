defmodule ExTTRPGDev.CLI.TableChangesTest do
  # What a table-play command changed, found by comparing the character
  # before and after (#359).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.TableChanges
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems

  # A first-level human fighter with every ability at 14: 12 hit points.
  setup_all do
    system = RuleSystems.load_system!("dnd_5e_srd")

    decisions = [
      %Decision{scope: nil, choice: "class", selection: "fighter"},
      %Decision{scope: nil, choice: "race", selection: "human"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    character = %{
      character
      | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14})
    }

    {:ok, system: system, character: character}
  end

  test "nothing changed is two empty lists", %{system: system, character: character} do
    assert TableChanges.between(system, character, character) == %{resources: [], applied: []}
  end

  test "a spend reports the resource, temporary pool first", %{system: system, character: c} do
    {:ok, c} = Characters.set_temporary(system, c, "hit_points", 3)
    {:ok, spent} = Characters.spend(system, c, "hit_points", 5)

    assert TableChanges.between(system, c, spent) == %{
             resources: [
               %{
                 id: "hit_points",
                 name: "Hit Points",
                 current_before: 12,
                 current: 10,
                 temporary_before: 3,
                 temporary: 0,
                 max_before: 12,
                 max: 12,
                 unlimited_before: false,
                 unlimited: false,
                 used_before: nil,
                 used: nil
               }
             ],
             applied: []
           }
  end

  describe "an unlimited resource" do
    # A human barbarian of `level` with every ability at 14.
    defp barbarian(system, level) do
      %{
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
            %Effect{
              target: {"character_trait", "experience_points", "total"},
              value: Enum.at([85_000, 355_000], div(level, 20))
            }
          ],
          level_classes: List.duplicate("barbarian", level - 1)
      }
    end

    test "reports its uses when nothing else moves (Relentless Rage, max 0)",
         %{system: system} do
      barbarian = barbarian(system, 11)
      {:ok, spent} = Characters.spend(system, barbarian, "relentless_rage", 1)

      assert %{
               resources: [
                 %{
                   id: "relentless_rage",
                   current_before: 0,
                   current: 0,
                   unlimited_before: true,
                   unlimited: true,
                   used_before: 0,
                   used: 1
                 }
               ]
             } = TableChanges.between(system, barbarian, spent)
    end

    test "reports a 20th-level barbarian's seventh rage", %{system: system} do
      {:ok, six_used} = Characters.spend(system, barbarian(system, 20), "rages", 6)
      {:ok, seventh} = Characters.spend(system, six_used, "rages", 1)

      assert %{resources: [%{id: "rages", current: 0, used_before: 6, used: 7}]} =
               TableChanges.between(system, six_used, seventh)
    end
  end

  test "what a hook did is reported with the change that ran it",
       %{system: system, character: c} do
    {:ok, down, %{overflow: 0}} = Characters.spend(system, c, "hit_points", 12, overflow: :clamp)

    assert %{
             resources: [%{id: "hit_points", current: 0}],
             applied: [
               %{
                 concept_type: "condition",
                 concept_id: "unconscious",
                 name: "Unconscious",
                 applied_before: false,
                 applied: true,
                 level_before: nil,
                 level: nil
               }
             ]
           } = TableChanges.between(system, c, down)
  end

  test "a level change is reported with both levels", %{system: system, character: c} do
    {:ok, tired} = Characters.apply_concept(system, c, "condition", "exhaustion", add_levels: 2)
    {:ok, rested} = Characters.trigger_event(system, tired, "long_rest")

    assert %{applied: [%{concept_id: "exhaustion", applied: true, level_before: 2, level: 1}]} =
             TableChanges.between(system, tired, rested)
  end

  test "a removed concept is reported as no longer applied", %{system: system, character: c} do
    {:ok, poisoned} = Characters.apply_concept(system, c, "condition", "poisoned")
    {:ok, cured} = Characters.remove_concept(system, poisoned, "condition", "poisoned")

    assert %{applied: [%{concept_id: "poisoned", applied_before: true, applied: false}]} =
             TableChanges.between(system, poisoned, cured)
  end

  test "hidden resources are left out", %{system: system, character: c} do
    # Every rest empties the hidden Hit Dice regain budget; a short rest
    # refills nothing else on a fresh character.
    {:ok, rested} = Characters.trigger_event(system, c, "short_rest")

    refute rested.resource_usage == c.resource_usage
    assert TableChanges.between(system, c, rested).resources == []
  end
end
