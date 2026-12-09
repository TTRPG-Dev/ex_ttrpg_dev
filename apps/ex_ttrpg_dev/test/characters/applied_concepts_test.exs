defmodule ExTTRPGDev.Characters.AppliedConceptsTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{AppliedConcept, Decision}
  alias ExTTRPGDevTest.AppliedFixture

  setup_all do
    %{system: AppliedFixture.system!()}
  end

  defp resolved(system, character), do: elem(Characters.resolved_state(system, character), 1)

  defp attack_bonus(system, character),
    do: resolved(system, character)[{"character_trait", "attack_bonus", "bonus"}]

  defp speed(system, character),
    do: resolved(system, character)[{"character_trait", "speed", "feet"}]

  defp apply!(system, character, id, opts \\ []) do
    {:ok, character} = Characters.apply_concept(system, character, "condition", id, opts)
    character
  end

  describe "apply_concept/5" do
    test "makes the concept active, so its contributes apply", %{system: system} do
      character = AppliedFixture.character()
      assert attack_bonus(system, character) == 0

      character = apply!(system, character, "poisoned")

      assert character.applied_concepts == [
               %AppliedConcept{type: "condition", id: "poisoned", level: 1}
             ]

      assert MapSet.member?(
               Characters.active_concepts(system, character),
               {"condition", "poisoned"}
             )

      assert attack_bonus(system, character) == -2
    end

    test "sets the concept's level and applied nodes", %{system: system} do
      character = AppliedFixture.character()
      before = resolved(system, character)
      assert before[{"condition", "raging", "level"}] == 0
      assert before[{"condition", "raging", "applied"}] == false

      after_applying = resolved(system, apply!(system, character, "raging"))
      assert after_applying[{"condition", "raging", "level"}] == 1
      assert after_applying[{"condition", "raging", "applied"}] == true
    end

    test "makes the concept's metadata the character's", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "raging")

      assert %{"damage_resistances" => ["bludgeoning", "piercing", "slashing"]} =
               Characters.concept_metadata(system, character, {"condition", "raging"})
    end

    test "follows the concept's decided choices, which are the character's to answer",
         %{system: system} do
      key = {"condition", "empowered"}
      refute Characters.has_concept?(system, AppliedFixture.character(), key)

      character = apply!(system, AppliedFixture.character(), "empowered")
      assert Characters.has_concept?(system, character, key)

      decision = %Decision{
        scope: {"condition", "empowered"},
        choice: "empowered_ability",
        selection: "strength"
      }

      decided = %{character | decisions: character.decisions ++ [decision]}
      assert resolved(system, decided)[{"ability", "strength", "bonus"}] == 2

      {:ok, removed} = Characters.remove_concept(system, decided, "condition", "empowered")
      assert resolved(system, removed)[{"ability", "strength", "bonus"}] == 0

      # The answer goes with it, so applying the concept again asks again.
      assert removed.decisions == AppliedFixture.character().decisions

      assert resolved(system, apply!(system, removed, "empowered"))[
               {"ability", "strength", "bonus"}
             ] == 0
    end

    test "stops counting answers anywhere under a removed concept", %{system: system} do
      decisions = [
        %Decision{scope: {"condition", "inspired"}, choice: "boon", selection: "mighty"},
        %Decision{scope: {"boon", "mighty"}, choice: "mighty_ability", selection: "strength"}
      ]

      character = AppliedFixture.character()

      character =
        apply!(system, %{character | decisions: character.decisions ++ decisions}, "inspired")

      assert resolved(system, character)[{"ability", "strength", "bonus"}] == 1

      {:ok, removed} = Characters.remove_concept(system, character, "condition", "inspired")
      assert resolved(system, removed)[{"ability", "strength", "bonus"}] == 0
      assert removed.decisions == AppliedFixture.character().decisions
    end

    test "keeps answers when re-applying changes a level", %{system: system} do
      decision = %Decision{scope: {"condition", "exhaustion"}, choice: "x", selection: "y"}
      character = apply!(system, AppliedFixture.character(), "exhaustion", level: 1)
      character = %{character | decisions: character.decisions ++ [decision]}

      assert decision in apply!(system, character, "exhaustion", level: 3).decisions
    end

    test "keeps answers under concepts the character still has", %{system: system} do
      # The background is the character's anyway, so its answer stays.
      decision = %Decision{scope: {"background", "soldier"}, choice: "x", selection: "y"}
      character = apply!(system, AppliedFixture.character(), "poisoned")
      character = %{character | decisions: character.decisions ++ [decision]}

      {:ok, removed} = Characters.remove_concept(system, character, "condition", "poisoned")
      assert decision in removed.decisions
    end

    test "re-applying a concept without levels changes nothing", %{system: system} do
      character =
        system
        |> apply!(AppliedFixture.character(), "poisoned")
        |> then(&apply!(system, &1, "raging"))

      assert apply!(system, character, "poisoned") == character
    end

    test "applies a leveled concept at the given level, gating its effects", %{system: system} do
      character = AppliedFixture.character()

      at_1 = apply!(system, character, "exhaustion", level: 1)
      assert speed(system, at_1) == 30

      at_2 = apply!(system, character, "exhaustion", level: 2)
      assert resolved(system, at_2)[{"condition", "exhaustion", "level"}] == 2
      assert speed(system, at_2) == 15
    end

    test "re-applying a leveled concept sets its level, keeping its place", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "exhaustion", level: 3))
        |> then(&apply!(system, &1, "poisoned"))
        |> then(&apply!(system, &1, "exhaustion", level: 1))

      assert [
               %AppliedConcept{id: "exhaustion", level: 1},
               %AppliedConcept{id: "poisoned"}
             ] = character.applied_concepts
    end

    test "adds levels, starting from 0 when not applied", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "exhaustion", add_levels: 1)
      assert [%AppliedConcept{id: "exhaustion", level: 1}] = character.applied_concepts

      character = apply!(system, character, "exhaustion", add_levels: 2)
      assert [%AppliedConcept{id: "exhaustion", level: 3}] = character.applied_concepts
    end

    test "stops adding levels at the concept's levels", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "exhaustion", level: 5)
      character = apply!(system, character, "exhaustion", add_levels: 3)
      assert [%AppliedConcept{level: 6}] = character.applied_concepts
    end

    test "removes the concept when losing levels brings it to 0", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "exhaustion", level: 2)

      lowered = apply!(system, character, "exhaustion", add_levels: -1)
      assert [%AppliedConcept{level: 1}] = lowered.applied_concepts

      assert apply!(system, lowered, "exhaustion", add_levels: -3).applied_concepts == []
    end

    test "losing levels of a concept that isn't applied changes nothing", %{system: system} do
      character = AppliedFixture.character()
      assert apply!(system, character, "exhaustion", add_levels: -1) == character
    end

    test "refuses a bad add_levels, or both level options", %{system: system} do
      character = AppliedFixture.character()
      key = {"condition", "exhaustion"}

      for n <- [0, 1.5, "1"] do
        assert {:error, {:invalid_add_levels, ^key, ^n, 6}} =
                 Characters.apply_concept(system, character, "condition", "exhaustion",
                   add_levels: n
                 )
      end

      assert {:error, {:conflicting_level_options, ^key}} =
               Characters.apply_concept(system, character, "condition", "exhaustion",
                 level: 1,
                 add_levels: 1
               )

      assert {:error, {:not_leveled, {"condition", "poisoned"}}} =
               Characters.apply_concept(system, character, "condition", "poisoned", add_levels: 1)
    end

    test "refuses a level outside the concept's levels", %{system: system} do
      character = AppliedFixture.character()
      key = {"condition", "exhaustion"}

      for level <- [0, 7, "2", 1.0] do
        assert {:error, {:invalid_level, ^key, ^level, 6}} =
                 Characters.apply_concept(system, character, "condition", "exhaustion",
                   level: level
                 )
      end

      assert {:error, {:level_required, ^key}} =
               Characters.apply_concept(system, character, "condition", "exhaustion")
    end

    test "refuses a level on a concept without levels, another type, or an unknown concept",
         %{system: system} do
      character = AppliedFixture.character()

      for {type, id, opts, reason} <- [
            {"condition", "poisoned", [level: 1], {:not_leveled, {"condition", "poisoned"}}},
            {"background", "soldier", [], {:not_appliable, "background"}},
            {"condition", "charmed", [], {:unknown_concept, {"condition", "charmed"}}}
          ] do
        assert {:error, ^reason} = Characters.apply_concept(system, character, type, id, opts)
      end
    end
  end

  describe "pending choices" do
    defp pending(system, character) do
      {:ok, %{choices: choices}} =
        Characters.pending_choices(system, character, resolved(system, character))

      Enum.filter(choices, &(&1[:scope_type] == "condition"))
    end

    test "list an applied concept's unanswered choices", %{system: system} do
      assert pending(system, AppliedFixture.character()) == []

      character = apply!(system, AppliedFixture.character(), "empowered")

      assert [%{id: "empowered_ability", scope_id: "empowered", options: ["strength"], count: 1}] =
               pending(system, character)
    end

    test "are answered by resolving pending choices", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "empowered")

      {resolved_character, _resolutions} = Characters.random_resolve_all(system, character)

      assert %Decision{selection: "strength"} =
               Enum.find(resolved_character.decisions, &(&1.scope == {"condition", "empowered"}))

      assert pending(system, resolved_character) == []
      assert resolved(system, resolved_character)[{"ability", "strength", "bonus"}] == 2
    end
  end

  describe "remove_concept/4" do
    test "makes the concept inactive again", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "poisoned")

      assert {:ok, removed} =
               Characters.remove_concept(system, character, "condition", "poisoned")

      assert removed.applied_concepts == []

      refute MapSet.member?(
               Characters.active_concepts(system, removed),
               {"condition", "poisoned"}
             )

      assert attack_bonus(system, removed) == 0
      assert resolved(system, removed)[{"condition", "poisoned", "applied"}] == false
    end

    test "changes nothing for a concept that isn't applied", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "poisoned")

      assert {:ok, ^character} =
               Characters.remove_concept(system, character, "condition", "raging")
    end

    test "refuses an unknown concept or a type that isn't appliable", %{system: system} do
      character = AppliedFixture.character()

      assert {:error, {:unknown_concept, {"condition", "charmed"}}} =
               Characters.remove_concept(system, character, "condition", "charmed")

      assert {:error, {:not_appliable, "background"}} =
               Characters.remove_concept(system, character, "background", "soldier")
    end

    test "removes an entry for a concept the system no longer declares", %{system: system} do
      stale = %AppliedConcept{type: "condition", id: "charmed"}
      character = AppliedFixture.character(applied_concepts: [stale])

      assert {:ok, %{applied_concepts: []}} =
               Characters.remove_concept(system, character, "condition", "charmed")
    end
  end

  test "an applied entry the system can't apply is ignored", %{system: system} do
    character =
      AppliedFixture.character(
        applied_concepts: [
          %AppliedConcept{type: "condition", id: "charmed"},
          %AppliedConcept{type: "background", id: "soldier"}
        ]
      )

    assert MapSet.equal?(
             Characters.active_concepts(system, character),
             MapSet.new([{"background", "soldier"}])
           )

    assert attack_bonus(system, character) == 0
  end

  describe "perform/4 with applies" do
    defp rages(system, character), do: Characters.resources(system, character)["rages"].current

    test "spends and applies together", %{system: system} do
      character = AppliedFixture.character()

      assert {:ok, raging, %{rolled: nil, restored: nil}} =
               Characters.perform(system, character, "rage")

      assert rages(system, raging) == 1
      assert [%AppliedConcept{id: "raging"}] = raging.applied_concepts
      assert attack_bonus(system, raging) == 2
    end

    test "applies nothing when the spend isn't affordable", %{system: system} do
      spent = AppliedFixture.character(resource_usage: %{"rages" => %{used: 2, temporary: 0}})

      assert {:error, {:insufficient_resource, "rages", 0}} =
               Characters.perform(system, spent, "rage")
    end

    test "restores and applies in one action", %{system: system} do
      hurt = AppliedFixture.character(resource_usage: %{"hit_points" => %{used: 5, temporary: 0}})

      assert {:ok, character, %{rolled: nil, restored: 3}} =
               Characters.perform(system, hurt, "battle_cry")

      assert Characters.resources(system, character)["hit_points"].current == 8
      assert [%AppliedConcept{id: "raging"}] = character.applied_concepts
    end

    test "applies a leveled concept at the action's level", %{system: system} do
      {:ok, character, _} = Characters.perform(system, AppliedFixture.character(), "overexert")
      assert [%AppliedConcept{id: "exhaustion", level: 2}] = character.applied_concepts
    end

    test "adds levels from the action's add_levels", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "exhaustion", level: 2)
      {:ok, character, _} = Characters.perform(system, character, "push_on")
      assert [%AppliedConcept{id: "exhaustion", level: 3}] = character.applied_concepts
    end

    test "removing the applied concept doesn't refund the spend", %{system: system} do
      {:ok, raging, _} = Characters.perform(system, AppliedFixture.character(), "rage")
      {:ok, calm} = Characters.remove_concept(system, raging, "condition", "raging")

      assert calm.applied_concepts == []
      assert rages(system, calm) == 1
    end
  end
end
