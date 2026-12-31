defmodule ExTTRPGDev.RuleSystem.RequiredFieldSelectionsTest do
  # InventoryRules.validate_required_field_selections/3: a requires_field
  # concept may only be selected into the inventory.
  use ExUnit.Case, async: true
  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDevTest.RollsFixture

  @cloak %{"requires_field" => "attuned"}

  defp check_selections(metadata, building_types \\ []) do
    %{{"equipment", "cloak"} => @cloak, {"equipment", "rope"} => %{}}
    |> Map.merge(metadata)
    |> InventoryRules.validate_required_field_selections(building_types, %{})
  end

  defp selection_error(path) do
    {:error,
     {:invalid_requires_field,
      "#{path} selects equipment('cloak'), whose effects apply only while an " <>
        "inventory item of it has attuned true; select it into the inventory " <>
        "(a choice with grants_to = \"inventory\") instead"}}
  end

  test "an inventory choice or one that can't pick it may select its type" do
    assert check_selections(%{
             {"background", "noble"} => %{
               "choices" => %{
                 "gear" => %{"type" => "equipment", "grants_to" => "inventory"},
                 "tool" => %{"type" => "equipment", "options" => ["rope"]}
               }
             }
           }) == :ok
  end

  test "refuses a choice that can make it active" do
    offered = %{"type" => "equipment", "options" => ["rope", "cloak"]}

    assert check_selections(%{{"background", "noble"} => %{"choices" => %{"gear" => offered}}}) ==
             selection_error("background('noble').choices.gear")

    # Without options, a choice offers every concept of its type.
    all = %{"type" => "equipment"}

    assert check_selections(%{{"background", "noble"} => %{"choices" => %{"gear" => all}}}) ==
             selection_error("background('noble').choices.gear")
  end

  test "refuses a table entry" do
    table = %{"entries" => ["a rope", %{"type" => "equipment", "id" => "cloak"}]}

    assert check_selections(%{{"table", "trinkets"} => table}) ==
             selection_error("table('trinkets').entries")
  end

  test "refuses a creature decision, and an instantiable concept itself" do
    creature = %{
      "fixed_values" => %{},
      "decisions" => [%{"choice" => "equipment", "selection" => "cloak"}]
    }

    assert check_selections(%{{"creature", "knight"} => creature}) ==
             selection_error("creature('knight').decisions")

    assert check_selections(%{{"equipment", "cloak"} => Map.put(@cloak, "fixed_values", %{})}) ==
             selection_error("equipment('cloak') (instantiable)")
  end

  test "refuses a building choice of its type" do
    assert check_selections(%{}, ["background", "equipment"]) ==
             selection_error("the character_choice of equipment")
  end

  test "fails the load" do
    {:ok, data} =
      RollsFixture.load_modified(fn dir ->
        RollsFixture.append(dir, "inventory_rules.toml", """
        [inventory_type.weapon.schema.attuned]
        type = "boolean"
        default = false
        """)

        RollsFixture.append(dir, "concepts/core.toml", """
        [weapon.flame_tongue]
        name = "Flame Tongue"
        requires_field = "attuned"

        [background.urchin.choices.keepsake]
        type = "weapon"
        options = ["flame_tongue"]
        """)
      end)

    assert {:error,
            {:invalid_requires_field,
             "background('urchin').choices.keepsake selects weapon('flame_tongue')" <> _}} =
             Graph.build(data)
  end
end
