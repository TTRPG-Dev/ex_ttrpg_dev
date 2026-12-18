defmodule ExTTRPGDevTest.Characters.KeptResourcesChanges do
  # Every change to a character records what it did to a kept resource
  # (`keeps = "current"`) and runs on_depleted for one it takes to 0, not
  # only applying and removing concepts (#333).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDevTest.GrantsFixture, as: Fixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  # The grants fixture, with a kept resource that empties from level 2 and
  # makes the character rage when it does.
  setup_all do
    {:ok, data} =
      Fixture.load_modified(fn dir ->
        File.write!(
          Path.join(dir, "module.toml"),
          """

          [[concept_type]]
          id = "resource"
          name = "Resource"

          [[concept_type]]
          id = "event"
          name = "Event"
          """,
          [:append]
        )

        File.write!(Path.join(dir, "concepts/resources.toml"), """
        [resource.focus]
        name = "Focus"
        max = "4 - 4 * min(1, character_trait('character_level').level - 1)"
        keeps = "current"

        [[resource.focus.on_depleted]]
        apply = {type = "condition", id = "raging"}
        """)
      end)

    {:ok, system: Fixture.build_system!(data)}
  end

  defp applied(character), do: Enum.map(character.applied_concepts, & &1.id)

  test "an award that empties one records the clamp and runs on_depleted", %{system: system} do
    character = Fixture.character("barbarian")
    assert resources!(system, character)["focus"] == %{current: 4, max: 4}

    {:ok, character, 100} =
      Characters.apply_award(system, character, "experience_points", 100)

    assert resources!(system, character)["focus"] == %{current: 0, max: 0}
    assert character.resource_usage["focus"] == %{used: 0, temporary: 0, counted_max: 0}
    assert applied(character) == ["raging"]
  end

  test "so does a level gained with level_up", %{system: system} do
    {:ok, character} = Characters.level_up(system, Fixture.character("barbarian"))

    assert character.resource_usage["focus"] == %{used: 0, temporary: 0, counted_max: 0}
    assert applied(character) == ["raging"]
  end

  test "a change that moves no max records nothing", %{system: system} do
    {:ok, character} = Characters.spend(system, Fixture.character("barbarian"), "focus", 1)

    assert character.resource_usage["focus"] == %{used: 1, temporary: 0, counted_max: 4}
    assert applied(character) == []
  end
end
