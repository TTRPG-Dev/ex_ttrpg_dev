defmodule ExTTRPGDevTest.Characters.InventoryItemSource do
  # A saved inventory item's source: what JSON it's written as and read from.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{Character, InventoryItem}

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
end
