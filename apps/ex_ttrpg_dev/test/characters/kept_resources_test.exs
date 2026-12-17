defmodule ExTTRPGDevTest.Characters.KeptResources do
  # Resources with `keeps = "current"`: what's left survives a change to
  # the max (#297). The fixture's Hit Dice max is the character level, so
  # a level change moves it.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDevTest.ClassLevelsFixture
  alias ExTTRPGDevTest.ResourcesFixture, as: Fixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  @hit_dice ~s|name = "Hit Dice"\n|

  setup_all do
    {:ok, system: system_with(@hit_dice <> ~s|keeps = "current"\n|)}
  end

  defp system_with(to) do
    {:ok, data} =
      Fixture.load_modified(fn dir ->
        Fixture.replace_in(dir, "concepts/resources.toml", @hit_dice, to)
      end)

    ClassLevelsFixture.build_system!(data)
  end

  defp hit_dice(system, character), do: resources!(system, character)["hit_dice"]

  # The same character's usage at another level (a level up or down).
  defp at_level(character, level),
    do: %{Fixture.character(level: level) | resource_usage: character.resource_usage}

  defp spent_at_level_4(system, n) do
    {:ok, character} = Characters.spend(system, Fixture.character(level: 4), "hit_dice", n)
    character
  end

  describe "keeps = \"current\"" do
    test "records the max usage was counted against", %{system: system} do
      character = spent_at_level_4(system, 1)

      assert character.resource_usage["hit_dice"] == %{used: 1, temporary: 0, counted_max: 4}
    end

    test "a higher max leaves current where it was", %{system: system} do
      character = system |> spent_at_level_4(1) |> at_level(6)

      assert hit_dice(system, character) == %{current: 3, max: 6}
    end

    test "a lower max clamps current to it", %{system: system} do
      assert hit_dice(system, system |> spent_at_level_4(1) |> at_level(2)) ==
               %{current: 2, max: 2}

      # Under the new max already: it stays.
      assert hit_dice(system, system |> spent_at_level_4(3) |> at_level(2)) ==
               %{current: 1, max: 2}
    end

    test "the used node reads the recounted usage", %{system: system} do
      character = system |> spent_at_level_4(1) |> at_level(6)
      {_effects, resolved} = Characters.resolved_state!(system, character)

      assert resolved[{"resource", "hit_dice", "used"}] == 3
    end

    test "a usage change counts against the new max", %{system: system} do
      character = system |> spent_at_level_4(1) |> at_level(6)

      {:ok, spent} = Characters.spend(system, character, "hit_dice", 1)
      assert spent.resource_usage["hit_dice"] == %{used: 4, temporary: 0, counted_max: 6}
      assert hit_dice(system, spent) == %{current: 2, max: 6}

      {:ok, restored} = Characters.restore(system, character, "hit_dice", 1)
      assert hit_dice(system, restored) == %{current: 4, max: 6}
    end

    test "a full resource keeps its entry, so a higher max doesn't refill it", %{
      system: system
    } do
      {:ok, rested} = Characters.restore(system, spent_at_level_4(system, 2), "hit_dice", 2)

      assert rested.resource_usage["hit_dice"] == %{used: 0, temporary: 0, counted_max: 4}
      assert hit_dice(system, at_level(rested, 6)) == %{current: 4, max: 6}
    end

    test "usage without a counted max (saved before it) moves with the max", %{
      system: system
    } do
      character =
        Fixture.character(level: 6, resource_usage: %{"hit_dice" => %{used: 1, temporary: 0}})

      assert hit_dice(system, character) == %{current: 5, max: 6}
    end

    test "an event's recovery and emptying record the max too", %{system: system} do
      character = system |> spent_at_level_4(3) |> at_level(6)

      # Recovers half of 6 onto the 1 left: 4 of 6.
      {:ok, rested} = Characters.trigger_event(system, character, "long_rest")
      assert rested.resource_usage["hit_dice"] == %{used: 2, temporary: 0, counted_max: 6}
    end

    test "counted_max survives a save" do
      usage = %{"hit_dice" => %{used: 1, temporary: 0, counted_max: 4}}
      original = %{Fixture.character() | resource_usage: usage}

      json = original |> Character.to_json_map() |> Jason.encode!()
      assert {:ok, %Character{resource_usage: ^usage}} = Character.from_json(json)
    end
  end

  describe "keeps = \"used\" (the default)" do
    test "records no counted max" do
      system = system_with(@hit_dice <> ~s|keeps = "used"\n|)
      {:ok, character} = Characters.spend(system, Fixture.character(level: 4), "hit_dice", 1)

      assert character.resource_usage["hit_dice"] == %{used: 1, temporary: 0}
      assert hit_dice(system, at_level(character, 6)) == %{current: 5, max: 6}
    end

    test "drops a counted max left from when the resource kept current" do
      system = system_with(@hit_dice)

      character =
        Fixture.character(
          level: 4,
          resource_usage: %{"hit_dice" => %{used: 1, temporary: 0, counted_max: 4}}
        )

      {:ok, spent} = Characters.spend(system, character, "hit_dice", 1)
      assert spent.resource_usage["hit_dice"] == %{used: 2, temporary: 0}
    end
  end

  test "keeps must be \"current\" or \"used\"" do
    {:ok, data} =
      Fixture.load_modified(fn dir ->
        Fixture.replace_in(dir, "concepts/resources.toml", @hit_dice, @hit_dice <> "keeps = 1\n")
      end)

    assert {:error, {:invalid_resource, message}} = Graph.build(data)
    assert message =~ ~s|resource('hit_dice').keeps must be "current" or "used"|
  end
end
