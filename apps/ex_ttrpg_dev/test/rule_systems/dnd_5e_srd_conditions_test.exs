defmodule ExTTRPGDevTest.RuleSystems.DnD5eSRDConditions do
  @moduledoc """
  Checks that the bundled `dnd_5e_srd` content declares the SRD's
  conditions (#226) and their effects on the character's own rolls and
  speed. These tests exercise system *content*, not library mechanics.
  """
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystems

  @conditions ~w(blinded charmed deafened exhaustion frightened grappled incapacitated
                 invisible paralyzed petrified poisoned prone restrained stunned unconscious)

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A level 1 human fighter with every ability at 10 and the given
  # conditions applied: an ID, or {id, opts} for apply_concept/5.
  defp character(system, conditions) do
    base = %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, 10}
          ),
        decisions: [
          %Decision{scope: nil, choice: "race", selection: "human"},
          %Decision{scope: nil, choice: "class", selection: "fighter"}
        ],
        effects: [],
        level_classes: []
    }

    Enum.reduce(conditions, base, fn condition, character ->
      {id, opts} = with id when is_binary(id) <- condition, do: {id, []}
      {:ok, applied} = Characters.apply_concept(system, character, "condition", id, opts)
      applied
    end)
  end

  defp roll(system, conditions, roll_id, concept_id),
    do: Characters.roll!(system, character(system, conditions), roll_id, concept_id)

  defp kinds(result), do: Enum.map(result.modifiers, & &1.kind)

  defp speed(system, conditions) do
    {_effects, values} = Characters.resolved_state!(system, character(system, conditions))
    Map.fetch!(values, {"character_trait", "speed", "amount"})
  end

  defp limit(system, conditions, field) do
    {_effects, values} = Characters.resolved_state!(system, character(system, conditions))
    Map.fetch!(values, {"character_trait", "condition_limits", field})
  end

  test "declares the 14 conditions and exhaustion, each with its SRD text", %{system: system} do
    declared =
      for {{"condition", id}, meta} <- system.concept_metadata do
        assert is_binary(meta["description"]) and meta["description"] != "", id
        id
      end

    # Plus states from the hit point rules (dead, stable), not Appendix A
    assert @conditions -- declared == []
    assert system.module.appliable_concept_types == ["condition"]
  end

  test "an unaffected character rolls and moves normally", %{system: system} do
    assert kinds(roll(system, [], "weapon_attack", "dagger")) == []
    assert kinds(roll(system, [], "skill_check", "stealth")) == []
    assert speed(system, []) == 30
  end

  test "attack disadvantage: blinded, poisoned, prone, restrained", %{system: system} do
    for condition <- ~w(blinded poisoned prone restrained) do
      assert kinds(roll(system, [condition], "weapon_attack", "dagger")) == ["disadvantage"],
             condition
    end
  end

  test "invisible attacks with advantage, and cancels a prone disadvantage", %{system: system} do
    assert %{mode: :advantage} = roll(system, ["invisible"], "weapon_attack", "dagger")
    assert %{mode: :normal} = roll(system, ["invisible", "prone"], "weapon_attack", "dagger")
  end

  test "poisoned has disadvantage on ability checks, not on saves", %{system: system} do
    assert kinds(roll(system, ["poisoned"], "skill_check", "athletics")) == ["disadvantage"]
    assert kinds(roll(system, ["poisoned"], "saving_throw", "constitution")) == []
  end

  test "restrained has disadvantage on Dexterity saves only", %{system: system} do
    assert kinds(roll(system, ["restrained"], "saving_throw", "dexterity")) == ["disadvantage"]
    assert kinds(roll(system, ["restrained"], "saving_throw", "strength")) == []
  end

  test "frightened's disadvantage is situational", %{system: system} do
    for {roll_id, concept} <- [{"skill_check", "stealth"}, {"weapon_attack", "dagger"}] do
      result = roll(system, ["frightened"], roll_id, concept)

      assert result.modifiers == []
      assert [%{kind: "disadvantage", situation: situation}] = result.situational
      assert situation =~ "source of its fear"
    end
  end

  test "grappled and restrained reduce speed to 0", %{system: system} do
    assert speed(system, ["grappled"]) == 0
    assert speed(system, ["restrained"]) == 0
    assert speed(system, ["grappled", "restrained"]) == 0
  end

  describe "exhaustion" do
    defp exhausted(level), do: [{"exhaustion", level: level}]

    test "level 1: disadvantage on ability checks only", %{system: system} do
      assert kinds(roll(system, exhausted(1), "skill_check", "stealth")) == ["disadvantage"]
      assert kinds(roll(system, exhausted(1), "weapon_attack", "dagger")) == []
      assert kinds(roll(system, exhausted(1), "saving_throw", "wisdom")) == []
      assert speed(system, exhausted(1)) == 30
    end

    test "level 2 halves speed, and a halving doesn't stack", %{system: system} do
      assert speed(system, exhausted(2)) == 15
      assert speed(system, exhausted(4)) == 15
    end

    test "level 3: disadvantage on attacks and saves", %{system: system} do
      assert kinds(roll(system, exhausted(3), "weapon_attack", "dagger")) == ["disadvantage"]
      assert kinds(roll(system, exhausted(3), "saving_throw", "wisdom")) == ["disadvantage"]
    end

    test "level 4 counts toward halving the hit point maximum", %{system: system} do
      assert limit(system, exhausted(3), "max_hit_points_halved") == 0
      assert limit(system, exhausted(4), "max_hit_points_halved") == 1
    end

    test "level 5 reduces speed to 0", %{system: system} do
      assert speed(system, exhausted(5)) == 0
      assert speed(system, exhausted(6)) == 0
    end
  end

  test "petrified resists every damage type", %{system: system} do
    petrified = character(system, ["petrified"])
    assert {"condition", "petrified"} in Characters.active_concepts(system, petrified)

    resistances =
      Characters.concept_metadata(system, petrified, {"condition", "petrified"})
      |> Map.fetch!("damage_resistances")

    damage_types = for {{"damage_type", id}, _} <- system.concept_metadata, do: id
    assert Enum.sort(resistances) == Enum.sort(damage_types)
  end

  test "removing a condition ends its effects", %{system: system} do
    grappled = character(system, ["grappled"])
    {:ok, freed} = Characters.remove_concept(system, grappled, "condition", "grappled")

    {_effects, values} = Characters.resolved_state!(system, freed)
    assert values[{"character_trait", "speed", "amount"}] == 30
  end
end
