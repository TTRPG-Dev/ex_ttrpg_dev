defmodule ExTTRPGDevTest.Characters.UnknownFields do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{Character, UnknownFields}

  doctest UnknownFields

  # A character as a newer library might save it: every object carries a
  # field this version doesn't know.
  defp future_json(overrides \\ %{}) do
    %{
      "name" => "Misu",
      "future_field" => %{"a" => 1},
      "generated_values" => %{"ability:strength:base_score" => 12},
      "metadata" => %{"slug" => "misu", "rule_system" => "sys", "future_meta" => true}
    }
    |> Map.merge(overrides)
    |> Jason.encode!()
  end

  defp round_trip(%Character{} = character),
    do: character |> Character.to_json_map() |> Jason.encode!() |> Character.from_json!()

  describe "top-level and metadata fields" do
    test "are kept on load and written back on save" do
      character = Character.from_json!(future_json())
      assert character.name == "Misu"

      json_map = Character.to_json_map(%{character | name: "Misu Park"})

      assert json_map["name"] == "Misu Park"
      assert json_map["future_field"] == %{"a" => 1}
      assert json_map["metadata"]["future_meta"] == true
      assert json_map["metadata"]["slug"] == "misu"
    end

    test "survive repeated round trips" do
      character = Character.from_json!(future_json())
      assert round_trip(round_trip(character)) == character
    end

    test "never shadow a known field" do
      character = Character.from_json!(future_json())

      character = %{
        character
        | unknown_fields: Map.put(character.unknown_fields, "name", "Impostor"),
          metadata: %{
            character.metadata
            | unknown_fields: Map.put(character.metadata.unknown_fields, "slug", "impostor")
          }
      }

      json_map = Character.to_json_map(character)
      assert json_map["name"] == "Misu"
      assert json_map["metadata"]["slug"] == "misu"
    end

    test "are kept on linked characters too" do
      owner = Character.from_json!(future_json())
      wolf = Character.from_json!(future_json(%{"name" => "Wolf", "future_field" => "wolfish"}))

      restored = round_trip(%{owner | linked_characters: %{"form" => wolf}})

      assert restored.linked_characters["form"].unknown_fields == %{"future_field" => "wolfish"}
    end

    test "a nested object's are its own, not its owner's" do
      json = future_json() |> Jason.decode!() |> Map.delete("future_field") |> Jason.encode!()
      character = Character.from_json!(json)

      assert character.unknown_fields == %{}
      assert character.metadata.unknown_fields == %{"future_meta" => true}
    end
  end
end
