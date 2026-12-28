defmodule ExTTRPGDevTest.Characters.ResourceActions do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDevTest.DeathSavesFixture
  alias ExTTRPGDevTest.ResourcesFixture

  setup_all do
    {:ok, system: ResourcesFixture.system!(), death_saves: DeathSavesFixture.system!()}
  end

  defp usage(used, temporary \\ 0), do: %{used: used, temporary: temporary}

  describe "resource_actions/2" do
    test "lists every action with the events it's limited to", %{system: system} do
      assert Characters.resource_actions(system, ResourcesFixture.character(level: 2)) ==
               {:ok,
                %{
                  "spend_hit_die" => %{available: true, during: ["short_rest"], error: nil},
                  "second_wind" => %{available: true, during: nil, error: nil}
                }}
    end

    test "an exchange is unavailable while its spend isn't affordable", %{system: system} do
      character =
        ResourcesFixture.character(level: 2, resource_usage: %{"hit_dice" => usage(2)})

      {:ok, actions} = Characters.resource_actions(system, character)

      assert actions["spend_hit_die"].available == false
      assert actions["second_wind"].available == true

      assert Characters.perform(system, character, "spend_hit_die", during: "short_rest") ==
               {:error, {:insufficient_resource, "hit_dice", 0}}
    end

    test "an exchange spending a resource whose max isn't a whole number is unavailable" do
      # Second Wind's max is 0.5, with 3 temporary uses held: affordable
      # by the numbers, but perform/4 refuses any spend of it.
      system =
        resources_with(
          ~s|[resource.second_wind]\nname = "Second Wind"\nmax = 1\n|,
          ~s|[resource.second_wind]\nname = "Second Wind"\nmax = "1 / 2"\ntemporary = true\n|
        )

      character = ResourcesFixture.character(resource_usage: %{"second_wind" => usage(0, 3)})

      {:ok, actions} = Characters.resource_actions(system, character)

      assert actions["second_wind"].available == false

      assert {:error, {:invalid_resource_max, "second_wind", _}} =
               Characters.perform(system, character, "second_wind")
    end

    test "an exchange restoring a resource whose max isn't a whole number is unavailable" do
      system =
        resources_with(
          ~s|max = "character_trait('max_hit_points').points"|,
          ~s|max = "character_trait('max_hit_points').points / 3"|
        )

      character = ResourcesFixture.character()

      {:ok, actions} = Characters.resource_actions(system, character)

      assert actions["second_wind"].available == false

      assert {:error, {:invalid_resource_max, "hit_points", _}} =
               Characters.perform(system, character, "second_wind")
    end

    test "a rolled action is unavailable while a resource its outcomes touch has a broken max" do
      {:ok, data} =
        DeathSavesFixture.load_with(
          "concepts/resources.toml",
          ~s|[resource.death_save_failures]\nname = "Death Save Failures"\nmax = 3|,
          ~s|[resource.death_save_failures]\nname = "Death Save Failures"\nmax = "3 / 2"|
        )

      system = ExTTRPGDevTest.ClassLevelsFixture.build_system!(data)
      down = DeathSavesFixture.character(resource_usage: %{"hit_points" => usage(67)})

      {:ok, actions} = Characters.resource_actions(system, down)

      assert actions["death_save"].available == false
    end

    test "an action is available only while its available_when holds",
         %{death_saves: system} do
      {:ok, standing} = Characters.resource_actions(system, DeathSavesFixture.character())

      down = DeathSavesFixture.character(resource_usage: %{"hit_points" => usage(67)})
      {:ok, dying} = Characters.resource_actions(system, down)

      assert standing["death_save"] == %{available: false, during: nil, error: nil}
      assert dying["death_save"] == %{available: true, during: nil, error: nil}
    end

    test "a number from available_when is truthy unless 0" do
      system = death_saves_with_condition("resource('hit_points').current")
      hurt = DeathSavesFixture.character(resource_usage: %{"hit_points" => usage(1)})
      down = DeathSavesFixture.character(resource_usage: %{"hit_points" => usage(67)})

      assert {:ok, %{"death_save" => %{available: true}}} =
               Characters.resource_actions(system, hurt)

      assert {:ok, %{"death_save" => %{available: false}}} =
               Characters.resource_actions(system, down)
    end

    test "an available_when that gives neither a boolean nor a number makes only its action unavailable" do
      system = death_saves_with_condition("dice(1, 4)")
      character = DeathSavesFixture.character()

      {:ok, actions} = Characters.resource_actions(system, character)

      assert %{available: false, error: {:invalid_action_condition, "death_save", _} = error} =
               actions["death_save"]

      assert {:error, ^error} = Characters.perform(system, character, "death_save")
      assert Enum.all?(Map.delete(actions, "death_save"), fn {_id, a} -> a.error == nil end)
    end
  end

  describe "an action restoring a temporary pool" do
    setup do
      system =
        resources_with(
          "[resource_action.second_wind]",
          """
          [resource_action.inspire]
          name = "Inspire"
          spends = {resource = "second_wind", amount = 1}
          restores = {resource = "hit_points", amount = 3, temporary = true}

          [resource_action.second_wind]\
          """
        )

      {:ok, system: system}
    end

    test "adds to the pool past the max, stacking", %{system: system} do
      character = ResourcesFixture.character(level: 2)
      {:ok, %{"hit_points" => full}} = Characters.resources(system, character)

      {:ok, inspired, %{rolled: nil, restored: 3}} =
        Characters.perform(system, character, "inspire")

      {:ok, inspired} = Characters.restore(system, inspired, "second_wind", 1)
      {:ok, inspired, _} = Characters.perform(system, inspired, "inspire")

      {:ok, %{"hit_points" => hit_points}} = Characters.resources(system, inspired)
      assert hit_points.current == full.current
      assert hit_points.temporary == 6
    end

    test "is available while the resource is full", %{system: system} do
      {:ok, actions} = Characters.resource_actions(system, ResourcesFixture.character(level: 2))

      assert actions["inspire"].available == true
    end
  end

  defp resources_with(from, to) do
    {:ok, data} =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(dir, "concepts/resources.toml", from, to)
      end)

    ExTTRPGDevTest.ClassLevelsFixture.build_system!(data)
  end

  defp death_saves_with_condition(formula) do
    DeathSavesFixture.system_with(
      "concepts/resources.toml",
      ~s|available_when = "resource('hit_points').current == 0"\nroll = "1d20"|,
      ~s|available_when = "#{formula}"\nroll = "1d20"|
    )
  end
end
