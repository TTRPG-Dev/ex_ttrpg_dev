defmodule ExTTRPGDev.CLI.InstanceSheetTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.{InstanceSheet, Serializer}
  alias ExTTRPGDev.RuleSystem.RuleModule
  alias ExTTRPGDev.RuleSystems
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  setup_all do
    %{srd: RuleSystems.load_system!("dnd_5e_srd")}
  end

  defp instance(system, type, id) do
    {:ok, character} = Characters.instantiate(system, type, id)
    character
  end

  describe "an SRD creature's sheet" do
    test "names the creature and lists its stat block", %{srd: srd} do
      sheet = InstanceSheet.serialize(srd, instance(srd, "creature", "wolf"))

      assert %{concept_type: "creature", concept_type_name: "Creature", id: "wolf", name: "Wolf"} =
               sheet

      assert sheet.details == [
               %{label: "Alignment", value: "unaligned"},
               %{label: "Creature Type", value: "beast"},
               %{label: "Hit Dice", value: "2d8 + 2"},
               %{label: "Size", value: "Medium"}
             ]

      assert [%{label: "Actions", items: [%{name: "Bite"}]}, %{label: "Traits", items: traits}] =
               sheet.sections

      assert Enum.map(traits, & &1.name) == ["Keen Hearing and Smell", "Pack Tactics"]
    end

    test "reads a table of values as one detail", %{srd: srd} do
      sheet = InstanceSheet.serialize(srd, instance(srd, "creature", "brown_bear"))
      assert %{label: "Other Speeds", value: "climb 30"} in sheet.details
    end

    test "leaves out what the sheet lists elsewhere and what the library reads", %{srd: srd} do
      labels =
        srd
        |> InstanceSheet.serialize(instance(srd, "creature", "wolf"))
        |> then(&Enum.map(&1.details ++ &1.sections, fn entry -> entry.label end))

      for hidden <- ["Skill Proficiencies", "Fixed Values", "Decisions", "Contributes", "Name"],
          do: refute(hidden in labels)
    end

    test "shows the challenge rating with the character's choices", %{srd: srd} do
      sheet =
        Serializer.serialize_character(srd, instance(srd, "creature", "mammoth"), nil, :default)

      assert %{type_name: "Challenge Rating", value: "6"} in sheet.choices
      refute Enum.any?(sheet.choices, &(&1.type_name == "Creature"))
    end

    test "shows a drow's race as identity only, with its stat block's own lists", %{srd: srd} do
      sheet =
        Serializer.serialize_character(srd, instance(srd, "creature", "drow"), nil, :default)

      assert %{type_name: "Race", value: "Elf", attributed: true} in sheet.choices

      assert %{label: "Languages", items: ["Elvish (Elvish)", "Undercommon (Elvish)"]} in sheet.character_lists

      assert %{label: "Skill Proficiencies", items: ["Perception", "Stealth"]} in sheet.character_lists
    end

    test "is absent for a character built the usual way", %{srd: srd} do
      pc = Character.gen_character!(srd, Characters.random_decisions(srd))

      assert InstanceSheet.serialize(srd, pc) == nil
      assert Serializer.serialize_character(srd, pc, nil, :default).instance == nil
    end
  end

  describe "rendering" do
    defp system(meta) do
      %LoadedSystem{
        module: %RuleModule{concept_types: [], character_lists: []},
        concept_metadata: %{{"npc", "guard"} => Map.put(meta, "fixed_values", %{})}
      }
    end

    defp render(meta) do
      character = %Character{
        decisions: [%Decision{scope: nil, choice: "npc", selection: "guard"}]
      }

      InstanceSheet.serialize(system(meta), character)
    end

    test "falls back to the concept type's ID and the concept's ID for names" do
      assert %{concept_type_name: "npc", name: "guard"} = render(%{})
    end

    test "joins a list of values, and skips values it can't show as text" do
      sheet =
        render(%{"languages_spoken" => ["Common", "Elvish"], "notes" => [[1, 2]], "empty" => []})

      assert sheet.details == [%{label: "Languages Spoken", value: "Common, Elvish"}]
    end

    test "an entry without a description reads as its other values" do
      sheet = render(%{"actions" => [%{"name" => "Spear", "to_hit" => 3, "damage" => "1d6 + 1"}]})

      assert sheet.sections == [
               %{label: "Actions", items: [%{name: "Spear", description: "1d6 + 1, 3"}]}
             ]
    end

    test "a list of tables isn't a section unless every entry has a name" do
      sheet = render(%{"actions" => [%{"name" => "Spear"}, %{"damage" => "1d6"}]})
      assert sheet.sections == []
    end
  end
end
