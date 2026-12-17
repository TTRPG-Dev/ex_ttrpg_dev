defmodule ExTTRPGDev.Characters.AppliedConceptsTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{AppliedConcept, Decision, Duration}
  alias ExTTRPGDev.Characters.Duration.{Countdown, TimeLeft}
  alias ExTTRPGDevTest.AppliedFixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  setup_all do
    %{system: AppliedFixture.system!()}
  end

  defp resolved(system, character), do: elem(Characters.resolved_state!(system, character), 1)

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
               %AppliedConcept{
                 type: "condition",
                 id: "poisoned",
                 level: 1,
                 durations: [%Duration{ends_on: []}]
               }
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

    test "re-applying a concept without levels or ends_on changes nothing", %{system: system} do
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

  describe "durations" do
    defp durations(character, id) do
      Enum.find(character.applied_concepts, &(&1.id == id)).durations
    end

    defp duration(countdowns),
      do: %Duration{ends_on: for({e, n} <- countdowns, do: %Countdown{event: e, remaining: n})}

    test "applying records the concept's ends_on", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "blessed")
      assert durations(character, "blessed") == [duration([{"turn_end", 10}])]

      character = apply!(system, character, "cursed")
      assert durations(character, "cursed") == [duration([{"long_rest", 1}])]
    end

    test "an ends_on given when applying replaces the concept's", %{system: system} do
      character =
        apply!(system, AppliedFixture.character(), "poisoned",
          ends_on: ["long_rest", %{"event" => "turn_end", "after" => 600}]
        )

      assert durations(character, "poisoned") ==
               [duration([{"long_rest", 1}, {"turn_end", 600}])]

      # An empty one lasts until removed.
      character = apply!(system, AppliedFixture.character(), "blessed", ends_on: [])
      assert durations(character, "blessed") == [%Duration{ends_on: []}]
    end

    test "a bad ends_on is refused", %{system: system} do
      key = {"condition", "poisoned"}

      for {ends_on, reason} <- [
            {"long_rest", {:not_a_list, "long_rest"}},
            {["dawn"], {:unknown_event, "dawn"}},
            {[%{"event" => "turn_end", "after" => 0}],
             {:invalid_entry, %{"event" => "turn_end", "after" => 0}}},
            {[%{event: "turn_end", after: 1}], {:invalid_entry, %{event: "turn_end", after: 1}}}
          ] do
        character = AppliedFixture.character()

        assert {:error, {:invalid_ends_on, ^key, ^reason}} =
                 Characters.apply_concept(system, character, "condition", "poisoned",
                   ends_on: ends_on
                 )
      end
    end

    test "re-applying adds a duration of its own", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "blessed"))
        |> then(&apply!(system, &1, "blessed", ends_on: ["long_rest"]))

      assert durations(character, "blessed") ==
               [duration([{"turn_end", 10}]), duration([{"long_rest", 1}])]

      # The same duration again would end with the first, so it isn't added.
      assert apply!(system, character, "blessed") == character
    end

    test "a duration that never ends replaces the others", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "blessed"))
        |> then(&apply!(system, &1, "blessed", ends_on: []))

      assert durations(character, "blessed") == [%Duration{ends_on: []}]
      assert apply!(system, character, "blessed") == character
    end

    test "an entry without recorded durations counts as the concept's own", %{system: system} do
      unrecorded = %AppliedConcept{type: "condition", id: "blessed", level: 1, durations: nil}
      character = AppliedFixture.character(applied_concepts: [unrecorded])

      character = apply!(system, character, "blessed", ends_on: ["long_rest"])

      assert durations(character, "blessed") ==
               [duration([{"turn_end", 10}]), duration([{"long_rest", 1}])]
    end

    test "gaining or setting levels adds a duration; losing them doesn't", %{system: system} do
      long_rest = [ends_on: ["long_rest"]]
      two_rests = [ends_on: [%{"event" => "long_rest", "after" => 2}]]

      character =
        apply!(system, AppliedFixture.character(), "exhaustion", [level: 2] ++ long_rest)

      assert durations(character, "exhaustion") == [duration([{"long_rest", 1}])]

      character = apply!(system, character, "exhaustion", [add_levels: 1] ++ two_rests)
      both = [duration([{"long_rest", 1}]), duration([{"long_rest", 2}])]
      assert durations(character, "exhaustion") == both

      lowered = apply!(system, character, "exhaustion", [add_levels: -1] ++ [ends_on: []])
      assert [%AppliedConcept{level: 2, durations: ^both}] = lowered.applied_concepts

      set = apply!(system, character, "exhaustion", level: 1, ends_on: [])

      assert [%AppliedConcept{level: 1, durations: [%Duration{ends_on: []}]}] =
               set.applied_concepts
    end
  end

  describe "lasts" do
    defp timed(countdowns, seconds),
      do: %{duration(countdowns) | time_left: %TimeLeft{remaining: seconds, unit: "second"}}

    test "applying records the concept's lasts in base units", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "mage_armored")
      assert durations(character, "mage_armored") == [timed([], 8 * 3600)]

      character = apply!(system, character, "frightened")
      assert durations(character, "frightened") == [timed([{"turn_end", 3}], 60)]
    end

    test "a lasts given when applying replaces the whole duration", %{system: system} do
      character =
        apply!(system, AppliedFixture.character(), "frightened",
          lasts: %{"amount" => 2, "unit" => "round"}
        )

      assert durations(character, "frightened") == [timed([], 12)]
    end

    test "an ends_on given when applying drops the concept's lasts", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "frightened", ends_on: ["long_rest"])
      assert durations(character, "frightened") == [duration([{"long_rest", 1}])]

      character = apply!(system, AppliedFixture.character(), "mage_armored", lasts: nil)
      assert durations(character, "mage_armored") == [%Duration{}]
    end

    test "both given when applying make one duration", %{system: system} do
      character =
        apply!(system, AppliedFixture.character(), "poisoned",
          lasts: %{"amount" => 1, "unit" => "hour"},
          ends_on: ["long_rest"]
        )

      assert durations(character, "poisoned") == [timed([{"long_rest", 1}], 3600)]
    end

    test "re-applying with another lasts adds a duration", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "mage_armored"))
        |> then(&apply!(system, &1, "mage_armored", lasts: %{"amount" => 1, "unit" => "minute"}))

      assert durations(character, "mage_armored") == [timed([], 8 * 3600), timed([], 60)]
    end

    test "the same time limit saved in another unit isn't added twice", %{system: system} do
      in_minutes = %Duration{time_left: %TimeLeft{remaining: 2, unit: "minute"}}
      entry = %AppliedConcept{type: "condition", id: "poisoned", durations: [in_minutes]}
      character = AppliedFixture.character(applied_concepts: [entry])

      assert apply!(system, character, "poisoned", lasts: %{"amount" => 120, "unit" => "second"}) ==
               character
    end

    test "a bad lasts is refused", %{system: system} do
      key = {"condition", "poisoned"}

      for {lasts, reason} <- [
            {%{"amount" => 1, "unit" => "day"}, {:unknown_time_unit, "day"}},
            {%{"amount" => 0, "unit" => "hour"},
             {:invalid_amount, %{"amount" => 0, "unit" => "hour"}}},
            {"1 hour", {:invalid_amount, "1 hour"}}
          ] do
        character = AppliedFixture.character()

        assert {:error, {:invalid_lasts, ^key, ^reason}} =
                 Characters.apply_concept(system, character, "condition", "poisoned",
                   lasts: lasts
                 )
      end
    end
  end

  describe "pass_time/4" do
    defp pass!(system, character, amount, unit) do
      {:ok, character} = Characters.pass_time(system, character, amount, unit)
      character
    end

    test "counts down time and ends the concept when it runs out", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "mage_armored")

      character = pass!(system, character, 7, "hour")
      assert durations(character, "mage_armored") == [timed([], 3600)]

      assert pass!(system, character, 60, "minute").applied_concepts == []
    end

    test "passes it in one step, in any unit", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "frightened")
      assert pass!(system, character, 9, "round").applied_concepts != []
      assert pass!(system, character, 10, "round").applied_concepts == []
    end

    test "triggers no events and leaves event countdowns alone", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "blessed")
      assert pass!(system, character, 24, "hour") == character
    end

    test "a duration with both ends on whichever comes first", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "frightened")

      {:ok, by_turns} = Characters.trigger_event(system, character, "turn_end")
      {:ok, by_turns} = Characters.trigger_event(system, by_turns, "turn_end")
      assert durations(by_turns, "frightened") == [timed([{"turn_end", 1}], 60)]
      {:ok, by_turns} = Characters.trigger_event(system, by_turns, "turn_end")
      assert by_turns.applied_concepts == []

      assert pass!(system, character, 1, "minute").applied_concepts == []
    end

    test "the concept stays applied while another duration runs", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "mage_armored"))
        |> then(&apply!(system, &1, "mage_armored", ends_on: ["long_rest"]))

      character = pass!(system, character, 8, "hour")
      assert durations(character, "mage_armored") == [duration([{"long_rest", 1}])]
    end

    test "an entry without recorded durations counts down the concept's own",
         %{system: system} do
      unrecorded = %AppliedConcept{type: "condition", id: "mage_armored", durations: nil}
      character = AppliedFixture.character(applied_concepts: [unrecorded])

      assert durations(pass!(system, character, 1, "hour"), "mage_armored") ==
               [timed([], 7 * 3600)]

      assert pass!(system, character, 0, "hour") == character
    end

    test "time left saved in another unit converts", %{system: system} do
      in_minutes = %Duration{time_left: %TimeLeft{remaining: 2, unit: "minute"}}
      gone = %Duration{time_left: %TimeLeft{remaining: 1, unit: "fortnight"}}

      entry = %AppliedConcept{
        type: "condition",
        id: "poisoned",
        durations: [in_minutes, gone]
      }

      character = pass!(system, AppliedFixture.character(applied_concepts: [entry]), 30, "second")
      assert durations(character, "poisoned") == [timed([], 90), gone]
    end

    test "an entry listed twice has the time passed once", %{system: system} do
      entry = %AppliedConcept{type: "condition", id: "mage_armored", level: 1, durations: nil}
      character = AppliedFixture.character(applied_concepts: [entry, entry])

      assert [%{durations: [passed]}, ^entry] =
               pass!(system, character, 5, "hour").applied_concepts

      assert passed == timed([], 3 * 3600)
    end

    test "refuses a bad amount or unit", %{system: system} do
      character = AppliedFixture.character()

      for {amount, unit, reason} <- [
            {1, "day", {:unknown_time_unit, "day"}},
            {-1, "hour", {:invalid_amount, -1}},
            {1.5, "hour", {:invalid_amount, 1.5}}
          ] do
        assert {:error, ^reason} = Characters.pass_time(system, character, amount, unit)
      end
    end

    test "refuses a system without time units" do
      {:ok, data} =
        AppliedFixture.load_modified(fn dir ->
          File.rm!(Path.join(dir, "concepts/time.toml"))
          File.rm!(Path.join(dir, "concepts/timed_conditions.toml"))
        end)

      system = ExTTRPGDevTest.ClassLevelsFixture.build_system!(data)

      assert {:error, :no_time_units} =
               Characters.pass_time(system, AppliedFixture.character(), 1, "hour")
    end
  end

  describe "trigger_event/3" do
    defp trigger!(system, character, event_id, times \\ 1) do
      Enum.reduce(1..times, character, fn _, character ->
        {:ok, character} = Characters.trigger_event(system, character, event_id)
        character
      end)
    end

    defp applied_ids(character), do: Enum.map(character.applied_concepts, & &1.id)

    test "a bare event ends the concept on its first occurrence", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "cursed")
      assert trigger!(system, character, "long_rest").applied_concepts == []
    end

    test "after = n ends it on the nth occurrence", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "blessed")

      character = trigger!(system, character, "turn_end", 9)
      assert durations(character, "blessed") == [duration([{"turn_end", 1}])]

      assert trigger!(system, character, "turn_end").applied_concepts == []
    end

    test "other events don't count", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "dodging")
      assert trigger!(system, character, "turn_end") == character
    end

    test "whichever of a duration's events comes first ends it", %{system: system} do
      character =
        apply!(system, AppliedFixture.character(), "poisoned",
          ends_on: ["long_rest", %{"event" => "turn_end", "after" => 600}]
        )

      counted = trigger!(system, character, "turn_end")
      assert durations(counted, "poisoned") == [duration([{"long_rest", 1}, {"turn_end", 599}])]

      assert trigger!(system, counted, "long_rest").applied_concepts == []
    end

    test "the concept stays applied while another duration runs", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "blessed", ends_on: ["turn_end"]))
        |> then(&apply!(system, &1, "blessed", ends_on: ["long_rest"]))

      character = trigger!(system, character, "turn_end")
      assert durations(character, "blessed") == [duration([{"long_rest", 1}])]

      assert trigger!(system, character, "long_rest").applied_concepts == []
    end

    test "an entry without recorded durations counts down the concept's own",
         %{system: system} do
      unrecorded = %AppliedConcept{type: "condition", id: "blessed", level: 1, durations: nil}
      character = AppliedFixture.character(applied_concepts: [unrecorded])

      assert trigger!(system, character, "long_rest") == character

      assert durations(trigger!(system, character, "turn_end"), "blessed") ==
               [duration([{"turn_end", 9}])]
    end

    test "a concept without ends_on stays applied", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "poisoned")
      assert applied_ids(trigger!(system, character, "long_rest")) == ["poisoned"]
    end

    test "ending a concept removes it as remove_concept/4 does", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "cursed")
      decision = %Decision{scope: {"condition", "cursed"}, choice: "x", selection: "y"}
      character = %{character | decisions: character.decisions ++ [decision]}

      {:ok, removed} = Characters.remove_concept(system, character, "condition", "cursed")
      assert trigger!(system, character, "long_rest") == removed
    end

    test "reduced_on lowers the level, and removes the concept at 0", %{system: system} do
      character = apply!(system, AppliedFixture.character(), "exhaustion", level: 2)

      character = trigger!(system, character, "long_rest")
      assert [%AppliedConcept{id: "exhaustion", level: 1}] = character.applied_concepts
      assert trigger!(system, character, "turn_end") == character

      assert trigger!(system, character, "long_rest").applied_concepts == []
    end

    test "a duration ending removes the concept before reduced_on applies", %{system: system} do
      character =
        apply!(system, AppliedFixture.character(), "exhaustion", level: 3, ends_on: ["long_rest"])

      assert trigger!(system, character, "long_rest").applied_concepts == []
    end

    test "recovers resources and counts durations in one call", %{system: system} do
      {:ok, character, _} = Characters.perform(system, AppliedFixture.character(), "rage")
      character = apply!(system, character, "cursed")

      rested = trigger!(system, character, "long_rest")
      assert rested.resource_usage == %{}
      assert applied_ids(rested) == ["raging"]
    end

    test "an entry listed twice counts the event once", %{system: system} do
      entry = %AppliedConcept{type: "condition", id: "blessed", level: 1, durations: nil}
      character = AppliedFixture.character(applied_concepts: [entry, entry])

      assert [%{durations: [counted]}, ^entry] =
               trigger!(system, character, "turn_end").applied_concepts

      assert counted == duration([{"turn_end", 9}])
    end

    test "an entry listed twice ends without crashing", %{system: system} do
      entry = %AppliedConcept{type: "condition", id: "cursed", level: 1, durations: nil}
      character = AppliedFixture.character(applied_concepts: [entry, entry])

      assert {:ok, %{applied_concepts: []}} =
               Characters.trigger_event(system, character, "long_rest")
    end

    test "an event that takes time passes it", %{system: system} do
      character =
        AppliedFixture.character()
        |> then(&apply!(system, &1, "mage_armored"))
        |> then(&apply!(system, &1, "frightened"))

      rested = trigger!(system, character, "short_rest")
      assert applied_ids(rested) == ["mage_armored"]
      assert durations(rested, "mage_armored") == [timed([], 7 * 3600)]

      # An event without takes passes no time.
      assert durations(trigger!(system, character, "turn_start"), "mage_armored") ==
               [timed([], 8 * 3600)]
    end

    test "leaves an entry the system can't apply", %{system: system} do
      stale = %AppliedConcept{type: "condition", id: "charmed", level: 1, durations: nil}
      character = AppliedFixture.character(applied_concepts: [stale])
      assert trigger!(system, character, "long_rest") == character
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

      {:ok, resolved_character, _resolutions} = Characters.random_resolve_all(system, character)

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
    defp rages(system, character), do: resources!(system, character)["rages"].current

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

      assert resources!(system, character)["hit_points"].current == 8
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

    test "applies with the action's lasts", %{system: system} do
      {:ok, character, _result} = Characters.perform(system, AppliedFixture.character(), "ward")

      assert [%AppliedConcept{id: "mage_armored", durations: [duration]}] =
               character.applied_concepts

      assert duration == %Duration{time_left: %TimeLeft{remaining: 3600, unit: "second"}}
    end

    test "applies with the action's ends_on", %{system: system} do
      {:ok, character, _result} =
        Characters.perform(system, AppliedFixture.character(), "frenzy")

      assert [%AppliedConcept{id: "raging", durations: [duration]}] =
               character.applied_concepts

      assert duration == %Duration{ends_on: [%Countdown{event: "turn_end", remaining: 10}]}
    end

    test "removing the applied concept doesn't refund the spend", %{system: system} do
      {:ok, raging, _} = Characters.perform(system, AppliedFixture.character(), "rage")
      {:ok, calm} = Characters.remove_concept(system, raging, "condition", "raging")

      assert calm.applied_concepts == []
      assert rages(system, calm) == 1
    end
  end
end
