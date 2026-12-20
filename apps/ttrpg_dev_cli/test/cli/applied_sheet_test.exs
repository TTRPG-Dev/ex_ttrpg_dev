defmodule ExTTRPGDev.CLI.AppliedSheetTest do
  # The sheet's applied-concepts section (#359).
  use ExUnit.Case, async: true
  doctest ExTTRPGDev.CLI.AppliedSheet

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.AppliedSheet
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
               durations: [%{ends_on: [], time_left: nil}]
             }
           ]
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
end
