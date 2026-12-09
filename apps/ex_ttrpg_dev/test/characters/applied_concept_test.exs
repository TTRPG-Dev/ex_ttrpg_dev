defmodule ExTTRPGDev.Characters.AppliedConceptTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{AppliedConcept, Character}

  describe "character JSON" do
    test "round-trip through JSON in order" do
      applied = [
        %AppliedConcept{type: "condition", id: "raging", level: 1},
        %AppliedConcept{type: "condition", id: "exhaustion", level: 3}
      ]

      original = ExTTRPGDevTest.AppliedFixture.character(applied_concepts: applied)
      json = original |> Character.to_json_map() |> Jason.encode!()

      assert {:ok, %Character{applied_concepts: ^applied}} = Character.from_json(json)
    end

    test "default to none for characters saved without them" do
      json =
        ExTTRPGDevTest.AppliedFixture.character()
        |> Character.to_json_map()
        |> Map.delete("applied_concepts")
        |> Jason.encode!()

      assert {:ok, %Character{applied_concepts: []}} = Character.from_json(json)
    end

    test "an entry without a level is at level 1" do
      json = applied_json([%{"type" => "condition", "id" => "poisoned"}])

      assert {:ok, %Character{applied_concepts: [%AppliedConcept{id: "poisoned", level: 1}]}} =
               Character.from_json(json)
    end

    test "a malformed entry is refused" do
      for {entry, expected} <- [
            {%{"type" => "condition", "id" => "exhaustion", "level" => 0}, "level"},
            {%{"type" => "condition", "id" => "exhaustion", "level" => "2"}, "level"},
            {%{"type" => "condition"}, "string type and id"}
          ] do
        assert {:error, {:invalid_character_data, message}} =
                 Character.from_json(applied_json([entry]))

        assert message =~ expected
      end
    end

    defp applied_json(entries) do
      ExTTRPGDevTest.AppliedFixture.character()
      |> Character.to_json_map()
      |> Map.put("applied_concepts", entries)
      |> Jason.encode!()
    end
  end
end
