defmodule ExTTRPGDevTest.Characters.AppliedList do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{AppliedConcept, Duration}
  alias ExTTRPGDev.Characters.Duration.Countdown
  alias ExTTRPGDevTest.AppliedFixture

  setup_all do
    {:ok, system: AppliedFixture.system!()}
  end

  describe "applied/2" do
    test "lists applied concepts in the order applied, with their durations",
         %{system: system} do
      {:ok, c} =
        Characters.apply_concept(system, AppliedFixture.character(), "condition", "blessed")

      {:ok, c} = Characters.apply_concept(system, c, "condition", "exhaustion", add_levels: 2)

      assert [
               %AppliedConcept{
                 id: "blessed",
                 level: 1,
                 durations: [%Duration{ends_on: [%Countdown{event: "turn_end", remaining: 10}]}]
               },
               %AppliedConcept{id: "exhaustion", level: 2, durations: [%Duration{ends_on: []}]}
             ] = Characters.applied(system, c)
    end

    test "fills in the concept's own duration for an entry saved without one",
         %{system: system} do
      saved = %AppliedConcept{type: "condition", id: "blessed", durations: nil}
      character = AppliedFixture.character(applied_concepts: [saved])

      assert [%AppliedConcept{durations: [%Duration{ends_on: [%Countdown{remaining: 10}]}]}] =
               Characters.applied(system, character)
    end

    test "leaves out concepts the system doesn't declare and second entries", %{system: system} do
      entries = [
        %AppliedConcept{type: "condition", id: "poisoned", durations: [Duration.new([])]},
        %AppliedConcept{type: "condition", id: "petrified", durations: [Duration.new([])]},
        %AppliedConcept{
          type: "condition",
          id: "poisoned",
          level: 3,
          durations: [Duration.new([])]
        }
      ]

      character = AppliedFixture.character(applied_concepts: entries)

      assert [%AppliedConcept{id: "poisoned", level: 1}] = Characters.applied(system, character)
    end
  end
end
