defmodule ExTTRPGDev.Characters.PcAvailableTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDevTest.PcAvailableFixture

  # The fixture's races: human and elf are offered; kobold (a root) and
  # drow (an option of elf's subrace choice) set pc_available = false.
  setup_all do
    %{system: PcAvailableFixture.system!()}
  end

  defp dexterity(system, character) do
    {_effects, resolved} = Characters.resolved_state!(system, character)
    resolved[{"ability", "dexterity", "total"}]
  end

  describe "root options" do
    test "leave out a concept with pc_available = false", %{system: system} do
      assert Enum.sort(Characters.root_concept_ids(system.concept_metadata, "race")) ==
               ["elf", "human"]
    end

    test "random generation never picks one", %{system: system} do
      for _ <- 1..20 do
        [root | _] = Characters.random_decisions(system)
        assert root.selection in ["elf", "human"]
      end
    end
  end

  describe "sub-choice options" do
    defp elf(system) do
      %Character{
        Character.gen_character!(system)
        | decisions: [%Decision{scope: nil, choice: "race", selection: "elf"}]
      }
    end

    defp subrace_def(system), do: Characters.fetch_choice_def!(system, {"race", "elf"}, "subrace")

    test "leave out a concept with pc_available = false", %{system: system} do
      assert Characters.valid_sub_choices(
               system,
               {"race", "elf"},
               subrace_def(system),
               elf(system)
             ) ==
               {:ok, ["high_elf"]}
    end

    test "random generation never picks one", %{system: system} do
      for _ <- 1..20 do
        decisions = Characters.random_decisions(system)
        refute Enum.any?(decisions, &(&1.selection == "drow"))
      end
    end
  end

  describe "existing data" do
    test "a saved character that selects one still evaluates", %{system: system} do
      character = %Character{
        Character.gen_character!(system)
        | generated_values: %{{"ability", "dexterity", "score"} => 10},
          decisions: [%Decision{scope: nil, choice: "race", selection: "kobold"}]
      }

      assert dexterity(system, character) == 12
    end

    test "a creature's decisions may select one", %{system: system} do
      {:ok, scout} = Characters.instantiate(system, "creature", "kobold_scout")

      assert %Decision{scope: nil, choice: "race", selection: "kobold"} in scout.decisions
      assert dexterity(system, scout) == 15
    end

    test "a saved elf whose subrace is one still evaluates", %{system: system} do
      character = %Character{
        elf(system)
        | generated_values: %{{"ability", "dexterity", "score"} => 10},
          decisions: [
            %Decision{scope: nil, choice: "race", selection: "elf"},
            %Decision{scope: {"race", "elf"}, choice: "subrace", selection: "drow"}
          ]
      }

      assert dexterity(system, character) == 12
    end
  end
end
