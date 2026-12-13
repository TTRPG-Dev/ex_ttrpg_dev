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
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A level 1 human fighter with every ability at 13 (14 with the human's
  # +1): 12 maximum hit points.
  defp fighter(system) do
    %{
      Character.gen_character!(system)
      | generated_values:
          Map.new(
            ~w(strength dexterity constitution intelligence wisdom charisma),
            &{{"ability", &1, "base_score"}, 13}
          ),
        decisions: [
          %Decision{scope: nil, choice: "race", selection: "human"},
          %Decision{scope: nil, choice: "class", selection: "fighter"}
        ],
        effects: [],
        level_classes: []
    }
  end

  defp current(system, character, id),
    do: Characters.resources(system, character)[id].current

  defp conditions(character), do: character.applied_concepts |> Enum.map(& &1.id) |> Enum.sort()

  defp damage(system, character, amount),
    do: Characters.spend(system, character, "hit_points", amount, overflow: :clamp)

  test "the fighter has 12 hit points", %{system: system} do
    assert current(system, fighter(system), "hit_points") == 12
  end

  describe "dropping to 0 hit points" do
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
end
