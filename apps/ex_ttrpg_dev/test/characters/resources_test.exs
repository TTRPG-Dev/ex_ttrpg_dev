defmodule ExTTRPGDevTest.Characters.Resources do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDevTest.ResourcesFixture, as: Fixture

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  defp usage(used, temporary \\ 0), do: %{used: used, temporary: temporary}

  describe "resources/2" do
    test "an unused character has every resource at its max", %{system: system} do
      assert Characters.resources(system, Fixture.character(level: 4)) == %{
               "hit_points" => %{current: 20, max: 20, temporary: 0},
               "hit_dice" => %{current: 4, max: 4},
               "second_wind" => %{current: 1, max: 1}
             }
    end

    test "current is max minus the stored usage", %{system: system} do
      character =
        Fixture.character(
          level: 4,
          resource_usage: %{"hit_points" => usage(7, 3), "hit_dice" => usage(1)}
        )

      resources = Characters.resources(system, character)

      assert resources["hit_points"] == %{current: 13, max: 20, temporary: 3}
      assert resources["hit_dice"] == %{current: 3, max: 4}
    end

    test "a max that drops below the usage clamps current at zero", %{system: system} do
      # 3 Hit Dice used at level 4, then the character drops to level 2.
      character = Fixture.character(level: 2, resource_usage: %{"hit_dice" => usage(3)})

      assert Characters.resources(system, character)["hit_dice"] == %{current: 0, max: 2}
    end

    test "usage of a resource the system doesn't declare is ignored", %{system: system} do
      character = Fixture.character(resource_usage: %{"mana" => usage(3)})

      assert Characters.resources(system, character)["hit_points"].current == 20
      refute Map.has_key?(Characters.resources(system, character), "mana")
    end
  end

  describe "formulas" do
    test "can read a resource's current and max", %{system: system} do
      character = Fixture.character(level: 3, resource_usage: %{"hit_dice" => usage(1)})
      {_effects, resolved} = Characters.resolved_state(system, character)

      assert resolved[{"resource", "hit_dice", "current"}] == 2
      assert resolved[{"resource", "hit_dice", "max"}] == 3
    end
  end

  describe "active_effects/2" do
    test "carries the stored usage to the used and temporary nodes", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(4, 2)})
      effects = Characters.active_effects(system, character)

      assert %Effect{source: nil, target: {"resource", "hit_points", "used"}, value: 4} in effects

      assert %Effect{source: nil, target: {"resource", "hit_points", "temporary"}, value: 2} in effects
    end

    test "has no usage effects for unused resources", %{system: system} do
      effects = Characters.active_effects(system, Fixture.character())

      refute Enum.any?(effects, &match?(%Effect{target: {"resource", _, _}}, &1))
    end
  end
end
