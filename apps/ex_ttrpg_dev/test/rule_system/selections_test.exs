defmodule ExTTRPGDevTest.RuleSystem.Selections do
  # Every route by which a concept can come to be selected, read once
  # (#336).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.Selections
  alias ExTTRPGDev.RuleSystem.Selections.Selection

  @metadata %{
    {"background", "acolyte"} => %{
      "choices" => %{
        "feat" => %{"type" => "feat", "options" => ["alert"]},
        "skill" => %{"type" => "skill"},
        "kit" => %{
          "type" => "equipment",
          "options" => ["holy_symbol"],
          "grants_to" => "inventory"
        },
        "bond" => %{"type" => "table", "table" => "boons"}
      },
      "grants" => [%{"type" => "feature", "id" => "shelter"}]
    },
    {"feat", "alert"} => %{},
    {"feat", "lucky"} => %{},
    {"skill", "religion"} => %{},
    {"skill", "insight"} => %{},
    {"equipment", "holy_symbol"} => %{},
    {"feature", "shelter"} => %{},
    {"table", "boons"} => %{"entries" => ["A text entry", %{"type" => "feat", "id" => "lucky"}]},
    {"character_progression", "feat_pick"} => %{"type" => "feat"},
    {"creature", "wolf"} => %{
      "fixed_values" => %{"ability('strength').score" => 12},
      "decisions" => [%{"choice" => "background", "selection" => "acolyte"}]
    }
  }

  test "a choice's filter narrows the concepts it can select" do
    metadata = %{
      {"race", "high_elf"} => %{
        "choices" => %{
          "cantrip" => %{
            "type" => "spell",
            "grants_to" => "inventory",
            "filter" => %{
              "level" => 0,
              "field_includes" => %{"field" => "classes", "value" => "wizard"}
            }
          }
        }
      },
      {"spell", "fire_bolt"} => %{"spell_level" => 0, "classes" => ["wizard"]},
      {"spell", "sacred_flame"} => %{"spell_level" => 0, "classes" => ["cleric"]},
      {"spell", "magic_missile"} => %{"spell_level" => 1, "classes" => ["wizard"]}
    }

    [selection] = Selections.of(metadata, {"race", "high_elf"})
    assert selection.options == :any

    assert Selections.concepts(selection, metadata, %{"spell" => "spell_level"}) ==
             [{"spell", "fire_bolt"}]
  end

  defp of_route(route),
    do: Enum.filter(Selections.all(@metadata, ["background"]), &(&1.route == route))

  test "a concept's choice" do
    assert [
             %Selection{
               from: {"background", "acolyte"},
               path: "background('acolyte').choices.feat",
               type: "feat",
               options: ["alert"]
             },
             %Selection{path: "background('acolyte').choices.skill", type: "skill", options: :any}
           ] = of_route(:choice)
  end

  test "a choice granting to the inventory" do
    assert [
             %Selection{
               path: "background('acolyte').choices.kit",
               type: "equipment",
               options: ["holy_symbol"]
             }
           ] = of_route(:inventory_choice)
  end

  test "a choice rolling on a table selects the table's concept entries" do
    assert [%Selection{path: "background('acolyte').choices.bond", options: ["boons"]} = choice] =
             of_route(:table_choice)

    assert Selections.concepts(choice, @metadata, %{}) == [{"feat", "lucky"}]
  end

  test "a table's concept entries" do
    assert [%Selection{from: {"table", "boons"}, path: "table('boons').entries", type: "feat"}] =
             of_route(:table_entry)
  end

  test "an instantiable concept selects itself, and its decisions" do
    assert [
             %Selection{
               path: "creature('wolf') (instantiable)",
               type: "creature",
               options: ["wolf"]
             }
           ] =
             of_route(:creature)

    assert [
             %Selection{
               path: "creature('wolf').decisions",
               type: "background",
               options: ["acolyte"]
             }
           ] = of_route(:creature_decision)
  end

  test "a character building choice" do
    assert [%Selection{from: nil, path: "the character_choice of background", options: :any}] =
             of_route(:building_choice)
  end

  test "a selection progression" do
    assert [
             %Selection{
               from: {"character_progression", "feat_pick"},
               type: "feat",
               options: :any
             } = progression
           ] = of_route(:progression)

    assert Selections.concepts(progression, @metadata, %{}) == [
             {"feat", "alert"},
             {"feat", "lucky"}
           ]
  end

  test "a grant" do
    assert [
             %Selection{
               from: {"background", "acolyte"},
               path: "background('acolyte').grants",
               type: "feature",
               options: ["shelter"]
             }
           ] = of_route(:grant)
  end

  test "choice targets are what a concept's choices could make active" do
    assert Enum.sort(Selections.choice_targets(@metadata, {"background", "acolyte"}, %{})) == [
             {"feat", "alert"},
             {"feat", "lucky"},
             {"skill", "insight"},
             {"skill", "religion"}
           ]
  end

  test "malformed choices, entries and decisions are left out" do
    metadata = %{
      {"background", "odd"} => %{"choices" => %{"x" => "not a table", "y" => %{"type" => 3}}},
      {"table", "odd"} => %{"entries" => "not a list"}
    }

    assert Selections.all(metadata, []) == []
  end
end
