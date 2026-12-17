defmodule ExTTRPGDevTest.Characters.ResourceHooks do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDevTest.DeathSavesFixture, as: Fixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  defp usage(used, temporary \\ 0), do: %{used: used, temporary: temporary}

  defp applied(character), do: character.applied_concepts |> Enum.map(& &1.id) |> Enum.sort()

  # 31 of 67 hit points left.
  defp wounded, do: Fixture.character(resource_usage: %{"hit_points" => usage(36)})

  defp at_zero(fields \\ []) do
    Fixture.character(Keyword.merge([resource_usage: %{"hit_points" => usage(67)}], fields))
  end

  defp unconscious_at_zero(system) do
    {:ok, character} = Characters.apply_concept(system, at_zero(), "condition", "unconscious")
    character
  end

  describe "on_depleted" do
    test "runs when a spend takes current to 0", %{system: system} do
      assert {:ok, character, %{overflow: 13}} =
               Characters.spend(system, wounded(), "hit_points", 44, overflow: :clamp)

      assert applied(character) == ["unconscious"]
    end

    test "an entry's when reads the spend's overflow", %{system: system} do
      # Massive damage: 140 from full leaves 73, at least the max of 67.
      assert {:ok, character, %{overflow: 73}} =
               Characters.spend(system, Fixture.character(), "hit_points", 140, overflow: :clamp)

      assert applied(character) == ["dead", "unconscious"]
    end

    test "an exact spend to 0 overflows by 0", %{system: system} do
      {:ok, character} = Characters.spend(system, wounded(), "hit_points", 31)

      assert applied(character) == ["unconscious"]
    end

    test "doesn't run when current was already 0", %{system: system} do
      assert {:ok, character, %{overflow: 100}} =
               Characters.spend(system, at_zero(), "hit_points", 100, overflow: :clamp)

      assert applied(character) == []
    end

    test "doesn't run when the temporary pool absorbs the spend", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(60, 10)})
      {:ok, character} = Characters.spend(system, character, "hit_points", 10)

      assert applied(character) == []
    end

    test "runs for a spend that empties the temporary pool and then current",
         %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(60, 10)})
      {:ok, character} = Characters.spend(system, character, "hit_points", 17)

      assert applied(character) == ["unconscious"]
    end
  end

  describe "on_replenished" do
    test "runs when a restore takes current up from 0", %{system: system} do
      character =
        unconscious_at_zero(system)
        |> Map.update!(:resource_usage, &Map.put(&1, "death_save_failures", usage(2)))

      {:ok, character} = Characters.restore(system, character, "hit_points", 8)

      assert applied(character) == []
      assert character.resource_usage == %{"hit_points" => usage(59)}
    end

    test "doesn't run when current was above 0", %{system: system} do
      {:ok, character} = Characters.apply_concept(system, wounded(), "condition", "stable")
      {:ok, character} = Characters.restore(system, character, "hit_points", 8)

      assert applied(character) == ["stable"]
    end

    test "doesn't run for a restore of 0", %{system: system} do
      character = unconscious_at_zero(system)

      assert {:ok, ^character} = Characters.restore(system, character, "hit_points", 0)
    end

    test "runs for an event's recovery", %{system: system} do
      {:ok, character} =
        Characters.trigger_event(system, unconscious_at_zero(system), "long_rest")

      assert applied(character) == []
      assert character.resource_usage == %{}
    end
  end

  describe "hooks triggered by hooks" do
    test "a hook's reset runs the reset resource's on_replenished" do
      # Healing resets the failures, which replenishes them.
      system =
        Fixture.system_with(
          "concepts/resources.toml",
          "[resource.death_save_failures]\nname = \"Death Save Failures\"\nmax = 3\n",
          """
          [resource.death_save_failures]
          name = "Death Save Failures"
          max = 3

          [[resource.death_save_failures.on_replenished]]
          remove = [{type = "condition", id = "dead"}]
          """
        )

      character =
        at_zero(resource_usage: %{"hit_points" => usage(67), "death_save_failures" => usage(3)})

      {:ok, character} = Characters.apply_concept(system, character, "condition", "dead")
      {:ok, character} = Characters.restore(system, character, "hit_points", 1)

      assert applied(character) == []
    end

    test "a hook's spend stops at 0 and runs the spent resource's on_depleted" do
      # Damage at 0 hit points: dropping there also costs 2 failures.
      system =
        Fixture.system_with(
          "concepts/resources.toml",
          ~s|[[resource.hit_points.on_depleted]]          # any drop to 0\n|,
          """
          [[resource.hit_points.on_depleted]]
          spend = {resource = "death_save_failures", amount = 2}

          [[resource.hit_points.on_depleted]]
          """
        )

      character =
        Fixture.character(
          resource_usage: %{"hit_points" => usage(60), "death_save_failures" => usage(2)}
        )

      {:ok, character} = Characters.spend(system, character, "hit_points", 7)

      assert character.resource_usage["death_save_failures"] == usage(3)
      assert applied(character) == ["dead", "unconscious"]
    end
  end

  describe "trigger_event/3" do
    test "emptying a resource runs its on_depleted hooks" do
      system =
        Fixture.system_with(
          "concepts/resources.toml",
          "[[resource.death_save_failures.on_depleted]]",
          "depletes_on = [\"long_rest\"]\n\n[[resource.death_save_failures.on_depleted]]"
        )

      {:ok, character} = Characters.trigger_event(system, Fixture.character(), "long_rest")

      assert character.resource_usage["death_save_failures"] == usage(3)
      assert applied(character) == ["dead"]
    end

    test "emptying then refilling on one event runs neither hook" do
      system =
        Fixture.system_with(
          "concepts/resources.toml",
          "[[resource.death_save_failures.on_depleted]]",
          "depletes_on = [\"long_rest\"]\nrecovers_on = [\"long_rest\"]\n\n" <>
            "[[resource.death_save_failures.on_depleted]]"
        )

      {:ok, character} = Characters.trigger_event(system, Fixture.character(), "long_rest")

      # Full before and after: on_depleted would have applied dead.
      assert character.resource_usage == %{}
      assert applied(character) == []
    end

    test "hooks run for the net change: refilled from 0 runs on_replenished", %{
      system: system
    } do
      {:ok, character} =
        Characters.trigger_event(system, unconscious_at_zero(system), "long_rest")

      assert applied(character) == []
    end

    test "every max is read before any hook runs" do
      # Depleting death_save_failures applies dead, which raises
      # death_save_successes' max to 4; successes is still emptied to the
      # max of 3 it had before the event.
      system =
        Fixture.system_with("concepts/resources.toml", [
          {"[[resource.death_save_failures.on_depleted]]",
           "depletes_on = [\"long_rest\"]\n\n[[resource.death_save_failures.on_depleted]]"},
          {"name = \"Death Save Successes\"\nmax = 3\n",
           "name = \"Death Save Successes\"\nmax = \"3 + condition('dead').level\"\n" <>
             "depletes_on = [\"long_rest\"]\n"}
        ])

      {:ok, character} = Characters.trigger_event(system, Fixture.character(), "long_rest")

      assert character.resource_usage["death_save_successes"] == usage(3)
      assert applied(character) == ["dead", "stable"]
    end
  end

  describe "a hook that fails at the table" do
    test "returns an error, and the change isn't made", %{system: system} do
      system =
        Fixture.system_with(
          "concepts/resources.toml",
          ~s|when = "overflow >= resource('hit_points').max"|,
          ~s|when = "dice(1, 4)"|
        )

      assert {:error,
              {:invalid_hook_condition, {"hit_points", :depleted, 2}, {:not_a_condition, _dice}}} =
               Characters.spend(system, wounded(), "hit_points", 31)
    end
  end

  describe "perform/4" do
    setup %{system: system} do
      system =
        Fixture.system_with("concepts/core.toml", "[event.long_rest]", """
        [resource.healing_pool]
        name = "Healing Pool"
        max = 1

        [[resource.healing_pool.on_depleted]]
        apply = {type = "condition", id = "stable"}

        [resource_action.lay_on_hands]
        name = "Lay on Hands"
        spends = {resource = "healing_pool", amount = 1}
        restores = {resource = "hit_points", amount = 5}

        [event.long_rest]\
        """)

      {:ok, system: system}
    end

    test "runs the hooks of the spend and of the restore", %{system: system} do
      {:ok, character, _result} =
        Characters.perform(system, unconscious_at_zero(system), "lay_on_hands")

      # The spent pool's on_depleted applied stable, then the restore's
      # on_replenished removed unconscious and stable.
      assert applied(character) == []
      assert resources!(system, character)["hit_points"].current == 5
    end
  end
end
