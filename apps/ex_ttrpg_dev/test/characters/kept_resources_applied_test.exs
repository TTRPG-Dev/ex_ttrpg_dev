defmodule ExTTRPGDevTest.Characters.KeptResourcesApplied do
  # Applying, removing or ending a concept records what it did to a kept
  # resource (`keeps = "current"`), and a kept resource it takes to 0 runs
  # its on_depleted hooks (#297).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDevTest.AppliedFixture, as: Fixture
  alias ExTTRPGDevTest.ClassLevelsFixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  # Hit points: 13, 6 with one level of exhaustion, 0 with two; 3 fewer
  # while frightened.
  @max "13 - 7 * min(1, condition('exhaustion').level) - " <>
         "6 * min(1, max(0, condition('exhaustion').level - 1)) - " <>
         "3 * condition('frightened').level"

  setup_all do
    {:ok, data} =
      Fixture.load_modified(fn dir ->
        Fixture.replace_in(
          dir,
          "concepts/resources.toml",
          "name = \"Hit Points\"\nmax = 10\nrecovers_on = [\"long_rest\"]\n",
          """
          name = "Hit Points"
          max = "#{@max}"
          keeps = "current"
          recovers_on = ["long_rest"]

          [[resource.hit_points.on_depleted]]
          apply = {type = "condition", id = "poisoned"}

          # Emptied while poisoned, which hit points' on_depleted applies.
          [resource.focus]
          name = "Focus"
          max = "4 - 4 * condition('poisoned').level"
          keeps = "current"

          [[resource.focus.on_depleted]]
          apply = {type = "condition", id = "dodging"}

          [resource.hit_points_extra]
          name = "Unkept"
          max = "#{@max}"
          """
        )
      end)

    {:ok, system: ClassLevelsFixture.build_system!(data)}
  end

  defp hit_points(system, character), do: resources!(system, character)["hit_points"]

  defp damaged(system, n) do
    {:ok, character} = Characters.spend(system, Fixture.character(), "hit_points", n)
    character
  end

  defp exhausted(system, character, level \\ 1) do
    {:ok, character} =
      Characters.apply_concept(system, character, "condition", "exhaustion", level: level)

    character
  end

  defp restored(system, character) do
    {:ok, character} = Characters.remove_concept(system, character, "condition", "exhaustion")
    character
  end

  defp applied(character), do: character.applied_concepts |> Enum.map(& &1.id) |> Enum.sort()

  test "a lower max under current leaves it, and removing the concept doesn't heal", %{
    system: system
  } do
    character = exhausted(system, damaged(system, 10))
    assert hit_points(system, character) == %{current: 3, max: 6}

    assert hit_points(system, restored(system, character)) == %{current: 3, max: 13}
  end

  # What a lazy recount alone reads as 10 of 13 again.
  test "the clamp is recorded, so removing the concept doesn't give it back", %{
    system: system
  } do
    character = exhausted(system, damaged(system, 3))
    assert hit_points(system, character) == %{current: 6, max: 6}
    assert character.resource_usage["hit_points"] == %{used: 0, temporary: 0, counted_max: 6}

    assert hit_points(system, restored(system, character)) == %{current: 6, max: 13}
  end

  test "an untouched resource records the clamp too", %{system: system} do
    character = exhausted(system, Fixture.character())

    assert hit_points(system, restored(system, character)) == %{current: 6, max: 13}
  end

  test "a resource that doesn't keep current moves with the max", %{system: system} do
    character = exhausted(system, Fixture.character())

    assert resources!(system, restored(system, character))["hit_points_extra"] ==
             %{current: 13, max: 13}
  end

  test "a concept that takes a kept resource to 0 runs on_depleted", %{system: system} do
    character = exhausted(system, damaged(system, 10), 2)

    assert hit_points(system, character) == %{current: 0, max: 0}
    assert applied(character) == ["exhaustion", "poisoned"]
  end

  # The load's cycle check can't see hooks reached through a hook's apply
  # or remove, so those record the clamp without running any.
  test "a concept a hook applies records the clamp but runs no hooks", %{system: system} do
    {:ok, character} = Characters.spend(system, Fixture.character(), "hit_points", 13)

    assert applied(character) == ["poisoned"]
    assert resources!(system, character)["focus"] == %{current: 0, max: 0}
    assert character.resource_usage["focus"] == %{used: 0, temporary: 0, counted_max: 0}
  end

  test "a resource already at 0 runs nothing", %{system: system} do
    at_zero = Fixture.character(resource_usage: %{"hit_points" => %{used: 13, temporary: 0}})
    character = exhausted(system, at_zero, 2)

    assert applied(character) == ["exhaustion"]
  end

  test "a concept ended by passing time records the change", %{system: system} do
    {:ok, character} =
      Characters.apply_concept(system, Fixture.character(), "condition", "frightened")

    assert hit_points(system, character) == %{current: 10, max: 10}

    {:ok, character} = Characters.pass_time(system, character, 1, "minute")
    assert applied(character) == []
    assert hit_points(system, character) == %{current: 10, max: 13}
  end

  test "a concept ended by an event records the change", %{system: system} do
    {:ok, character} =
      Characters.apply_concept(system, Fixture.character(), "condition", "frightened")

    character =
      Enum.reduce(1..3, character, fn _, acc ->
        {:ok, acc} = Characters.trigger_event(system, acc, "turn_end")
        acc
      end)

    assert applied(character) == []
    assert hit_points(system, character) == %{current: 10, max: 13}
  end

  test "an event that recovers fully and ends the concept leaves it full", %{system: system} do
    # A long rest recovers hit points, then reduces exhaustion to 0.
    character = exhausted(system, damaged(system, 10))
    {:ok, rested} = Characters.trigger_event(system, character, "long_rest")

    assert applied(rested) == []
    assert hit_points(system, rested) == %{current: 13, max: 13}
  end

  test "an action that applies a concept records the change", %{system: system} do
    # Push On: one level of exhaustion.
    {:ok, character, _} = Characters.perform(system, damaged(system, 3), "push_on")

    assert hit_points(system, restored(system, character)) == %{current: 6, max: 13}
  end
end
