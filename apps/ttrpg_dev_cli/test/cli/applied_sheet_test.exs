defmodule ExTTRPGDev.CLI.AppliedSheetTest do
  # The sheet's applied-concepts section, and changes to applied concepts
  # in table-play reports (#359).
  use ExUnit.Case, async: true
  doctest ExTTRPGDev.CLI.AppliedSheet

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.{AppliedSheet, TableChanges}
  alias ExTTRPGDev.CLI.Test.AppliedSystem

  setup_all do
    {:ok, system: AppliedSystem.system!()}
  end

  defp apply!(system, character, id, opts \\ []) do
    {:ok, applied} = Characters.apply_concept(system, character, "condition", id, opts)
    applied
  end

  test "an applied concept shows its level and what each duration has left",
       %{system: system} do
    frightened = apply!(system, AppliedSystem.soldier(), "frightened")
    character = apply!(system, frightened, "exhaustion", add_levels: 2)

    assert AppliedSheet.applied(system, character) == [
             %{
               concept_type: "condition",
               concept_id: "frightened",
               name: "Frightened",
               type_name: "Condition",
               level: nil,
               inactive: false,
               durations: [
                 %{
                   ends_on: [%{event: "turn_end", name: "End of Turn", remaining: 3}],
                   time_left: %{amount: 1, unit: "minute", unit_name: "Minute"}
                 }
               ]
             },
             %{
               concept_type: "condition",
               concept_id: "exhaustion",
               name: "Exhaustion",
               type_name: "Condition",
               level: 2,
               inactive: false,
               durations: [%{ends_on: [], time_left: nil}]
             }
           ]
  end

  test "a hidden applied concept is left out, here and in change reports", %{system: system} do
    meta = put_in(system.concept_metadata, [{"condition", "poisoned"}, "hidden"], true)
    system = %{system | concept_metadata: meta}
    character = apply!(system, AppliedSystem.soldier(), "poisoned")

    assert AppliedSheet.applied(system, character) == []
    assert TableChanges.between(system, AppliedSystem.soldier(), character).applied == []
  end

  test "an entry the system no longer declares is listed inactive, and removing it is reported",
       %{system: system} do
    dropped = %ExTTRPGDev.Characters.AppliedConcept{
      type: "condition",
      id: "dazed",
      durations: [%ExTTRPGDev.Characters.Duration{}]
    }

    character = %{AppliedSystem.soldier() | applied_concepts: [dropped]}

    assert [%{concept_id: "dazed", name: "dazed", inactive: true, level: nil, durations: []}] =
             AppliedSheet.applied(system, character)

    {:ok, removed} = Characters.remove_concept(system, character, "condition", "dazed")

    assert removed.applied_concepts == []

    assert %{applied: [%{concept_id: "dazed", applied_before: true, applied: false}]} =
             TableChanges.between(system, character, removed)
  end

  test "time left is shown in the largest unit it's a whole number of", %{system: system} do
    character = apply!(system, AppliedSystem.soldier(), "mage_armored")
    {:ok, passed} = Characters.pass_time(system, character, 1, "round")

    assert [%{durations: [%{time_left: %{amount: 8, unit: "hour"}}]}] =
             AppliedSheet.applied(system, character)

    # 8 hours less 6 seconds is 4799 rounds.
    assert [%{durations: [%{time_left: %{amount: 4799, unit: "round", unit_name: "Round"}}]}] =
             AppliedSheet.applied(system, passed)
  end

  describe "TableChanges" do
    test "applying again reports the concept's new duration", %{system: system} do
      once = apply!(system, AppliedSystem.soldier(), "frightened")
      twice = apply!(system, once, "frightened", lasts: %{"amount" => 1, "unit" => "hour"})

      assert %{
               applied: [
                 %{concept_id: "frightened", applied_before: true, applied: true} = change
               ]
             } =
               TableChanges.between(system, once, twice)

      assert length(change.durations) == 2
    end

    test "passing time reports what's left, and a duration running out as ended",
         %{system: system} do
      character = apply!(system, AppliedSystem.soldier(), "frightened")
      {:ok, later} = Characters.pass_time(system, character, 5, "round")
      {:ok, gone} = Characters.pass_time(system, later, 5, "round")

      assert %{
               applied: [%{applied: true, durations: [%{time_left: %{amount: 5, unit: "round"}}]}]
             } =
               TableChanges.between(system, character, later)

      assert %{applied: [%{applied_before: true, applied: false, durations: []}]} =
               TableChanges.between(system, later, gone)
    end
  end
end
