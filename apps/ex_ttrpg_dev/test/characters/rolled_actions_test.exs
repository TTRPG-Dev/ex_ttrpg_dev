defmodule ExTTRPGDevTest.Characters.RolledActions do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDevTest.DeathSavesFixture, as: Fixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  @resources "concepts/resources.toml"
  @saving_throws "concepts/saving_throws.toml"

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  defp usage(used), do: %{used: used, temporary: 0}

  defp applied(character), do: character.applied_concepts |> Enum.map(& &1.id) |> Enum.sort()

  # The death save with its d20 replaced by `roll`: "<n>d1" rolls a
  # natural n every time.
  defp rolling(roll), do: Fixture.system_with(@resources, ~s|roll = "1d20"|, ~s|roll = "#{roll}"|)

  # Unconscious at 0 hit points, with the given death save usage.
  defp dying(system, usage \\ %{}) do
    character =
      Fixture.character(resource_usage: Map.put(usage, "hit_points", usage(67)))

    {:ok, character} = Characters.apply_concept(system, character, "condition", "unconscious")
    character
  end

  describe "perform/4 on a rolled outcome action" do
    test "applies the first outcome whose when holds for the roll" do
      system = rolling("9d1")

      assert {:ok, character, %{roll: 9, outcome: 4}} =
               Characters.perform(system, dying(system), "death_save")

      assert character.resource_usage["death_save_failures"] == usage(1)
    end

    test "an earlier outcome wins over a later one that also holds" do
      # 20 is also >= 10, but the natural 20 outcome comes first.
      system = rolling("20d1")

      assert {:ok, character, %{roll: 20, outcome: 1}} =
               Characters.perform(
                 system,
                 dying(system, %{"death_save_failures" => usage(2)}),
                 "death_save"
               )

      # Regaining a hit point ran on_replenished: conscious, tallies reset.
      assert resources!(system, character)["hit_points"].current == 1
      assert applied(character) == []
      refute Map.has_key?(character.resource_usage, "death_save_failures")
    end

    test "an outcome's spend stops at 0 and runs the resource's hooks" do
      # A natural 1 counts two failures, with one left to go.
      system = rolling("1d1")
      character = dying(system, %{"death_save_failures" => usage(2)})

      assert {:ok, character, %{roll: 1, outcome: 2}} =
               Characters.perform(system, character, "death_save")

      assert character.resource_usage["death_save_failures"] == usage(3)
      assert applied(character) == ["dead", "unconscious"]
    end

    test "the third success applies stable" do
      system = rolling("10d1")
      character = dying(system, %{"death_save_successes" => usage(2)})

      assert {:ok, character, %{roll: 10, outcome: 3}} =
               Characters.perform(system, character, "death_save")

      assert applied(character) == ["stable", "unconscious"]
    end

    test "when reads the natural roll, before the dice's modifier, and total after it" do
      system = rolling("dice(10, 1) - 5")

      assert {:ok, _character, %{roll: 10, total: 5, outcome: 3, roll_result: nil}} =
               Characters.perform(system, dying(system), "death_save")
    end

    test "no outcome matching changes nothing" do
      # Without the fallback outcome, a 5 matches nothing.
      system =
        rolling("5d1")
        |> Map.update!(:concept_metadata, fn metadata ->
          update_in(metadata[{"resource_action", "death_save"}]["outcomes"], &Enum.drop(&1, -1))
        end)

      character = dying(system)

      assert {:ok, ^character, %{roll: 5, outcome: nil}} =
               Characters.perform(system, character, "death_save")
    end

    test "is refused while available_when is false, before rolling", %{system: system} do
      assert Characters.perform(system, Fixture.character(), "death_save") ==
               {:error, {:action_unavailable, "death_save"}}
    end

    test "honours during as an exchange does" do
      system =
        Fixture.system_with(
          @resources,
          ~s|roll = "1d20"|,
          ~s|roll = "1d20"\nduring = ["long_rest"]|
        )

      assert {:error, {:not_available_during, "death_save", ["long_rest"], nil}} =
               Characters.perform(system, dying(system), "death_save")
    end

    test "a roll formula that doesn't give dice is an error" do
      system = rolling("20")

      assert Characters.perform(system, dying(system), "death_save") ==
               {:error, {:invalid_roll, "death_save", {:not_dice, 20}}}
    end

    test "an outcome's when that fails to evaluate is an error" do
      system = Fixture.system_with(@resources, ~s|when = "roll == 20"|, ~s|when = "dice(1, 4)"|)

      assert {:error, {:invalid_outcome_condition, "death_save", 1, {:not_a_condition, _}}} =
               Characters.perform(system, dying(system), "death_save")
    end
  end

  describe "perform/4 on an action that makes one of the system's rolls" do
    # The saving throw's d20 replaced by `dice`, the death save's bonus by
    # `bonus`.
    defp making(dice, bonus \\ 0) do
      Fixture.system_with(@saving_throws, [
        {~s|dice = "1d20"|, ~s|dice = "#{dice}"|},
        {~s|modifier.base = "0"|, ~s|modifier.base = "#{bonus}"|}
      ])
    end

    defp exhausted(system, character) do
      {:ok, character} = Characters.apply_concept(system, character, "condition", "exhausted")
      character
    end

    test "outcomes read the natural roll and the total with the roll's bonus" do
      # A natural 8 with a +2 bonus is a success at 10.
      system = making("8d1", 2)

      assert {:ok, character, %{roll: 8, total: 10, outcome: 3, roll_result: result}} =
               Characters.perform(system, dying(system), "death_saving_throw")

      assert character.resource_usage["death_save_successes"] == usage(1)
      assert %{roll_id: "saving_throw", concept_id: "death", bonus: 2, mode: :normal} = result
    end

    test "a natural 20 or 1 is read before the bonus" do
      system = making("1d1", 15)

      assert {:ok, _character, %{roll: 1, total: 16, outcome: 2}} =
               Characters.perform(system, dying(system), "death_saving_throw")
    end

    test "the character's roll modifiers apply" do
      system = making("1d20")
      character = exhausted(system, dying(system))

      assert {:ok, _character, %{roll_result: result}} =
               Characters.perform(system, character, "death_saving_throw")

      assert result.mode == :disadvantage
      assert [%{kind: "disadvantage", source: {"condition", "exhausted"}}] = result.modifiers
      assert result.dropped.total >= result.total
    end

    test "outcomes' total includes extra dice" do
      # A natural 7 with 3 from bonus dice is a success at 10.
      system = making("7d1")
      {:ok, blessed} = Characters.apply_concept(system, dying(system), "condition", "blessed")

      assert {:ok, _character, %{roll: 7, total: 10, outcome: 3, roll_result: result}} =
               Characters.perform(system, blessed, "death_saving_throw")

      assert [%{kind: "bonus_dice", total: 3}] = result.extra_dice
    end

    test "is refused while available_when is false, before rolling" do
      system = making("1d20")

      assert Characters.perform(system, Fixture.character(), "death_saving_throw") ==
               {:error, {:action_unavailable, "death_saving_throw"}}
    end
  end

  describe "available_when on an exchange" do
    test "gates it too" do
      system =
        Fixture.system_with("concepts/core.toml", "[event.long_rest]", """
        [resource.second_wind]
        name = "Second Wind"
        max = 1

        [resource_action.second_wind]
        name = "Second Wind"
        available_when = "resource('hit_points').current >= 1"
        spends = {resource = "second_wind", amount = 1}
        restores = {resource = "hit_points", amount = 5}

        [event.long_rest]\
        """)

      assert Characters.perform(system, dying(system), "second_wind") ==
               {:error, {:action_unavailable, "second_wind"}}

      assert {:ok, _character, _result} =
               Characters.perform(system, Fixture.character(), "second_wind")
    end
  end
end
