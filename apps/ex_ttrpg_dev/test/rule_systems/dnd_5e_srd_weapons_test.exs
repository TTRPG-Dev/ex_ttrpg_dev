defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDWeapons do
  @moduledoc """
  Checks the bundled `dnd_5e_srd` weapons' attack and damage rolls (#219):
  system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A character with every ability at 10 but those in `scores`.
  defp character(system, scores \\ %{}, fields \\ []) do
    generated =
      ~w(strength dexterity constitution intelligence wisdom charisma)
      |> Map.new(&{{"ability", &1, "base_score"}, Map.get(scores, &1, 10)})

    struct!(
      %{Character.gen_character!(system) | generated_values: generated, level_classes: []},
      fields
    )
  end

  defp weapons(system) do
    for {{"equipment", id}, %{"category" => "weapon"} = meta} <- system.concept_metadata,
        do: {id, meta}
  end

  test "every weapon has an attack bonus, and every one that deals damage a damage bonus", %{
    system: system
  } do
    for {id, meta} <- weapons(system) do
      assert Map.has_key?(system.nodes, {"equipment", id, "attack_bonus"}), id

      assert Map.has_key?(system.nodes, {"equipment", id, "damage_bonus"}) ==
               Map.has_key?(meta, "damages"),
             id
    end
  end

  test "every weapon that deals damage can roll it, on a critical too", %{system: system} do
    character = character(system)

    for {id, %{"damages" => _}} <- weapons(system), critical <- [false, true] do
      assert %{total: total} =
               Characters.roll!(system, character, "weapon_damage", id, critical: critical)

      assert is_integer(total), id
    end
  end

  test "a blowgun deals a flat 1 piercing, which a critical doesn't double", %{system: system} do
    character = character(system, %{"dexterity" => 14})

    for critical <- [false, true] do
      assert %{dice: "1", bonus: 2, rolls: [], parts: [%{type: "piercing", total: 1}], total: 3} =
               Characters.roll!(system, character, "weapon_damage", "blowgun", critical: critical)
    end
  end

  test "a damage roll is the weapon's typed dice plus the attack's ability modifier", %{
    system: system
  } do
    strong = character(system, %{"strength" => 14, "dexterity" => 18})

    assert %{
             dice: "1d8",
             bonus: 2,
             parts: [%{dice: "1d8", type: "slashing", rolls: [d8]}],
             total: total
           } = Characters.roll!(system, strong, "weapon_damage", "longsword")

    assert total == d8 + 2

    # Finesse: the higher of Strength and Dexterity; ranged: Dexterity.
    assert %{bonus: 4, parts: [%{type: "piercing"}]} =
             Characters.roll!(system, strong, "weapon_damage", "dagger")

    assert %{bonus: 4, dice: "1d8"} = Characters.roll!(system, strong, "weapon_damage", "longbow")
  end

  test "the damage bonus leaves out proficiency, which only the attack adds", %{system: system} do
    character = character(system, %{"strength" => 14})
    {_effects, resolved} = Characters.resolved_state!(system, character)
    pb = resolved[{"character_trait", "proficiency_bonus", "bonus"}]

    proficient =
      %{
        character
        | effects: [
            %ExTTRPGDev.RuleSystem.Effect{
              target: {"equipment", "longsword", "is_proficient"},
              value: 1
            }
          ]
      }

    assert %{bonus: attack} = Characters.roll!(system, proficient, "weapon_attack", "longsword")
    assert %{bonus: 2} = Characters.roll!(system, proficient, "weapon_damage", "longsword")
    assert attack == 2 + pb
  end

  test "a versatile weapon rolls its two-handed damage", %{system: system} do
    assert %{dice: "1d10", parts: [%{type: "slashing"}]} =
             Characters.roll!(system, character(system), "versatile_damage", "longsword")

    assert_raise RuntimeError, ~r/does not have/, fn ->
      Characters.roll!(system, character(system), "versatile_damage", "dagger")
    end
  end

  test "a critical hit rolls the damage dice twice, the modifier once", %{system: system} do
    character = character(system, %{"strength" => 14})

    # A greatsword deals 2d6.
    assert %{dice: "4d6", bonus: 2, critical: true, rolls: [_, _, _, _] = rolls, total: total} =
             Characters.roll!(system, character, "weapon_damage", "greatsword", critical: true)

    assert total == Enum.sum(rolls) + 2
  end

  describe "Archery" do
    defp fighter(system, style) do
      decisions = [
        %Decision{scope: nil, choice: "class", selection: "fighter"},
        %Decision{scope: {"class", "fighter"}, choice: "fighting_style", selection: style}
      ]

      character(system, %{}, decisions: decisions)
    end

    defp attack_bonus(system, character, weapon),
      do: Characters.roll!(system, character, "weapon_attack", weapon).bonus

    test "adds 2 to attacks with ranged weapons, not to melee or damage", %{system: system} do
      archer = fighter(system, "archery")
      duelist = fighter(system, "dueling")

      for weapon <- ~w(longbow light_crossbow sling net),
          do:
            assert(
              attack_bonus(system, archer, weapon) == attack_bonus(system, duelist, weapon) + 2
            )

      # A dagger can be thrown, but it's a melee weapon.
      for weapon <- ~w(longsword dagger),
          do:
            assert(attack_bonus(system, archer, weapon) == attack_bonus(system, duelist, weapon))

      assert Characters.roll!(system, archer, "weapon_damage", "longbow").bonus ==
               Characters.roll!(system, duelist, "weapon_damage", "longbow").bonus
    end

    test "is offered to a fighter as a choice", %{system: system} do
      options =
        system.concept_metadata[{"class", "fighter"}]["choices"]["fighting_style"]["options"]

      assert "archery" in options
      assert Enum.all?(options, &Map.has_key?(system.concept_metadata, {"fighting_style", &1}))
    end
  end
end
