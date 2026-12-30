defmodule ExTTRPGDevTest.Characters.ChoiceFilter do
  # A choice's `filter` narrows what it offers and accepts (#222).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDev.RuleSystem.RuleModule
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @choice %{
    "type" => "spell",
    "filter" => %{"level" => 0, "field_includes" => %{"field" => "classes", "value" => "wizard"}}
  }

  @system %LoadedSystem{
    module: %RuleModule{
      concept_types: [%RuleModule.ConceptType{id: "spell", level_field: "spell_level"}]
    },
    concept_metadata: %{
      {"race", "high_elf"} => %{"choices" => %{"cantrip" => @choice}},
      {"spell", "fire_bolt"} => %{"spell_level" => 0, "classes" => ["wizard"]},
      {"spell", "mage_hand"} => %{"spell_level" => 0, "classes" => ["bard", "wizard"]},
      {"spell", "sacred_flame"} => %{"spell_level" => 0, "classes" => ["cleric"]},
      {"spell", "magic_missile"} => %{"spell_level" => 1, "classes" => ["wizard"]}
    }
  }

  test "the raw options are the concepts passing the filter" do
    assert Characters.sub_choice_options(@system, @choice) == ["fire_bolt", "mage_hand"]
  end

  test "a declared options list is filtered too" do
    choice = Map.put(@choice, "options", ["magic_missile", "fire_bolt"])
    assert Characters.sub_choice_options(@system, choice) == ["fire_bolt"]
  end

  test "the valid options for a character are the filtered ones" do
    assert {:ok, ["fire_bolt", "mage_hand"]} =
             Characters.valid_sub_choices(
               @system,
               {"race", "high_elf"},
               @choice,
               %Character{decisions: []}
             )
  end

  defp build_with_filter(filter) do
    Graph.build(%{
      nodes: %{},
      rolling_methods: %{},
      effects: [],
      concept_metadata: %{
        {"race", "high_elf"} => %{
          "choices" => %{"cantrip" => %{"type" => "spell", "filter" => filter}}
        },
        {"spell", "fire_bolt"} => %{"spell_level" => 0, "classes" => ["wizard"]}
      }
    })
  end

  test "a filter of level and field_includes builds" do
    assert {:ok, _} = build_with_filter(@choice["filter"])
  end

  for {label, filter, says} <- [
        {"a progression-only key", %{"max_level_node" => "x"},
         "may only have level and field_includes, got: max_level_node"},
        {"a non-integer level", %{"level" => "0"}, ~s|.level must be an integer, got: "0"|},
        {"a malformed field_includes", %{"field_includes" => "wizard"},
         "field_includes must be a table"},
        {"a filter that isn't a table", "wizard", ~s|filter must be a table, got: "wizard"|}
      ] do
    test "a filter with #{label} fails the load" do
      assert {:error, {:invalid_choice_filter, message}} =
               build_with_filter(unquote(Macro.escape(filter)))

      assert message =~ "race('high_elf').choices.cantrip.filter"
      assert message =~ unquote(says)
    end
  end
end
