defmodule ExTTRPGDev.Characters.AppliedConceptTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{AppliedConcept, Character, Duration}
  alias ExTTRPGDev.Characters.Duration.{Countdown, TimeLeft}

  doctest Duration

  describe "character JSON" do
    test "round-trip through JSON in order" do
      applied = [
        %AppliedConcept{type: "condition", id: "raging", level: 1, durations: [%Duration{}]},
        %AppliedConcept{type: "condition", id: "exhaustion", level: 3, durations: [%Duration{}]}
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
      json = applied_json([%{"type" => "condition", "id" => "poisoned", "durations" => [%{}]}])

      assert {:ok, %Character{applied_concepts: [%AppliedConcept{id: "poisoned", level: 1}]}} =
               Character.from_json(json)
    end

    test "round-trip durations" do
      applied = [
        %AppliedConcept{
          type: "condition",
          id: "blessed",
          level: 1,
          durations: [
            %Duration{ends_on: [%Countdown{event: "turn_end", remaining: 4}]},
            %Duration{ends_on: []},
            %Duration{ends_on: [], time_left: %TimeLeft{remaining: 600, unit: "second"}}
          ]
        }
      ]

      original = ExTTRPGDevTest.AppliedFixture.character(applied_concepts: applied)
      json_map = Character.to_json_map(original)

      assert [%{"durations" => [blessed, indefinite, timed]}] = json_map["applied_concepts"]

      assert timed == %{"ends_on" => [], "time_left" => %{"remaining" => 600, "unit" => "second"}}
      assert blessed == %{"ends_on" => [%{"event" => "turn_end", "remaining" => 4}]}
      assert indefinite == %{"ends_on" => []}

      assert {:ok, %Character{applied_concepts: ^applied}} =
               Character.from_json(Jason.encode!(json_map))
    end

    test "a malformed entry is refused" do
      for {entry, expected} <- [
            {%{"type" => "condition", "id" => "exhaustion", "level" => 0, "durations" => [%{}]},
             "level"},
            {%{"type" => "condition", "id" => "cursed"}, "missing required field \"durations\""},
            {%{"type" => "condition", "id" => "cursed", "durations" => []}, "has no durations"},
            {%{"type" => "condition", "id" => "cursed", "durations" => %{}}, "must be a list"},
            {%{"type" => "condition", "id" => "cursed", "durations" => [[]]}, "an object"},
            {%{"type" => "condition", "id" => "cursed", "durations" => [%{"ends_on" => 1}]},
             "ends_on must be a list"},
            {%{
               "type" => "condition",
               "id" => "cursed",
               "durations" => [%{"ends_on" => [%{"event" => "long_rest", "remaining" => 0}]}]
             }, "positive integer remaining"},
            {%{
               "type" => "condition",
               "id" => "cursed",
               "durations" => [%{"ends_on" => [%{"remaining" => 1}]}]
             }, "string event"},
            {%{
               "type" => "condition",
               "id" => "cursed",
               "durations" => [%{"time_left" => %{"remaining" => 0, "unit" => "second"}}]
             }, "positive integer remaining and a string unit"},
            {%{"type" => "condition", "id" => "exhaustion", "level" => "2", "durations" => [%{}]},
             "level"},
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
