defmodule ExTTRPGDevTest.Characters.InventoryItemSource do
  # An inventory item's source: what JSON it's written as and read from,
  # and what the routes adding items record.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  defp with_item(item_json) do
    ExTTRPGDevTest.ResourcesFixture.character()
    |> Character.to_json_map()
    |> Map.put("inventory", [
      Map.merge(
        %{"concept_type" => "spell", "concept_id" => "fire_bolt", "fields" => %{}},
        item_json
      )
    ])
    |> Jason.encode!()
  end

  test "round-trips as a type:id string" do
    {:ok, character} = Character.from_json(with_item(%{"source" => "class:wizard"}))
    assert [%InventoryItem{source: {"class", "wizard"}}] = character.inventory

    assert [%{"source" => "class:wizard"}] = Character.to_json_map(character)["inventory"]
  end

  test "an item without one loads with none and is written without the key" do
    {:ok, character} = Character.from_json(with_item(%{}))
    assert [%InventoryItem{source: nil}] = character.inventory

    [item_json] = Character.to_json_map(character)["inventory"]
    refute Map.has_key?(item_json, "source")
  end

  test "a source that isn't a type:id string is rejected" do
    for bad <- ["wizard", 5] do
      assert {:error, {:invalid_character_data, message}} =
               Character.from_json(with_item(%{"source" => bad}))

      assert message =~ ~s|inventory item source must be a "type:id" string|
    end
  end

  test "a granted item round-trips its flag, and others are written without it" do
    {:ok, character} = Character.from_json(with_item(%{"granted" => true}))
    assert [%InventoryItem{granted: true}] = character.inventory
    assert [%{"granted" => true}] = Character.to_json_map(character)["inventory"]

    {:ok, plain} = Character.from_json(with_item(%{}))
    assert [%InventoryItem{granted: false}] = plain.inventory
    refute Map.has_key?(hd(Character.to_json_map(plain)["inventory"]), "granted")

    assert {:error, {:invalid_character_data, message}} =
             Character.from_json(with_item(%{"granted" => "yes"}))

    assert message =~ "inventory item granted must be a boolean"
  end

  describe "items from a character's decisions" do
    setup do
      {:ok, rules} =
        InventoryRules.from_map(%{
          "inventory_type" => %{
            "spell" => %{"schema" => %{"prepared" => %{"type" => "boolean", "default" => false}}}
          }
        })

      system = %LoadedSystem{
        inventory_rules: rules,
        concept_metadata: %{
          {"race", "tiefling"} => %{
            "starting_equipment" => [%{"type" => "spell", "id" => "thaumaturgy"}]
          },
          {"race", "high_elf"} => %{
            "choices" => %{"cantrip" => %{"type" => "spell", "grants_to" => "inventory"}}
          }
        }
      }

      {:ok, system: system}
    end

    test "starting equipment records the concept listing it", %{system: system} do
      decisions = [%Decision{scope: nil, choice: "race", selection: "tiefling"}]

      assert {:ok, %{items: [item], errors: []}} =
               Character.inventory_from_decisions(decisions, system)

      assert %InventoryItem{concept_id: "thaumaturgy", source: {"race", "tiefling"}} = item
    end

    test "a choice that grants items records the concept whose choice it is",
         %{system: system} do
      decisions = [
        %Decision{scope: {"race", "high_elf"}, choice: "cantrip", selection: "fire_bolt"}
      ]

      assert {:ok, %{items: [item], errors: []}} =
               Character.inventory_from_decisions(decisions, system)

      assert %InventoryItem{concept_id: "fire_bolt", source: {"race", "high_elf"}} = item
    end
  end
end
