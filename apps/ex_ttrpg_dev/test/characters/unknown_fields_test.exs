defmodule ExTTRPGDevTest.Characters.UnknownFields do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, UnknownFields}
  alias ExTTRPGDevTest.{AppliedFixture, UnknownFieldsFixture}

  doctest UnknownFields

  # A character as a newer library might save it: every object carries a
  # field this version doesn't know.
  defp future_json(overrides \\ %{}) do
    %{
      "name" => "Misu",
      "future_field" => %{"a" => 1},
      "generated_values" => %{"ability:strength:base_score" => 12},
      "applied_concepts" => [],
      "linked_characters" => %{},
      "resource_usage" => %{},
      "metadata" => %{
        "slug" => "misu",
        "rule_system" => "sys",
        "future_meta" => true,
        "rule_system_version" => "1.0.0"
      }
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

  describe "nested fields" do
    setup do
      json =
        future_json(%{
          "decisions" => [
            %{"scope" => nil, "choice" => "class", "selection" => "wizard", "future_key" => 3}
          ],
          "effects" => [%{"target" => "ability:strength:bonus", "value" => 1, "future_key" => 4}],
          "inventory" => [
            %{
              "concept_type" => "item",
              "concept_id" => "rope",
              "fields" => %{"length" => 50, "knotted" => true},
              "future_key" => 5
            }
          ],
          "pending_choice_slots" => [
            %{
              "progression_id" => "feats",
              "earned_at_level" => 4,
              "max_level_cap" => nil,
              "future_key" => 6
            }
          ],
          "applied_concepts" => [
            %{
              "type" => "condition",
              "id" => "poisoned",
              "level" => 1,
              "durations" => [%{"ends_on" => []}],
              "future_key" => 7
            }
          ]
        })

      {:ok, character: Character.from_json!(json)}
    end

    test "are kept on load and written back on save", %{character: character} do
      json_map = Character.to_json_map(%{character | name: "Misu Park"})

      assert hd(json_map["decisions"])["future_key"] == 3
      assert hd(json_map["effects"])["future_key"] == 4
      assert hd(json_map["inventory"])["future_key"] == 5
      assert hd(json_map["pending_choice_slots"])["future_key"] == 6
      assert hd(json_map["applied_concepts"])["future_key"] == 7
    end

    test "leave the known fields as they were", %{character: character} do
      assert [%{selection: "wizard", apply: true}] = character.decisions
      assert [%{target: {"ability", "strength", "bonus"}, value: 1}] = character.effects

      assert [%{concept_id: "rope", fields: %{"length" => 50, "knotted" => true}}] =
               character.inventory

      assert [%{progression_id: "feats", earned_at_level: 4}] = character.pending_choice_slots
      assert [%{id: "poisoned", level: 1}] = character.applied_concepts
    end

    test "survive repeated round trips", %{character: character} do
      assert round_trip(round_trip(character)) == character
    end

    test "never shadow a known field", %{character: character} do
      [decision] = character.decisions
      shadowing = %{"text" => "impostor", "apply" => false, "selection" => "rogue"}
      decision = %{decision | unknown_fields: Map.merge(decision.unknown_fields, shadowing)}

      [encoded] = Character.to_json_map(%{character | decisions: [decision]})["decisions"]

      assert encoded == %{
               "scope" => nil,
               "choice" => "class",
               "selection" => "wizard",
               "future_key" => 3
             }
    end

    test "a slot without unknown keys loads like a freshly earned one" do
      slot = %{"progression_id" => "feats", "earned_at_level" => 4, "max_level_cap" => 1}
      character = Character.from_json!(future_json(%{"pending_choice_slots" => [slot]}))

      assert character.pending_choice_slots == [
               %{progression_id: "feats", earned_at_level: 4, max_level_cap: 1}
             ]
    end
  end

  # Guards against a field being written but not declared known: it would
  # come back as unknown as well. Every optional field is set, so every
  # key to_json_map/1 can write is written.
  test "nothing the library writes reads back as unknown" do
    character =
      UnknownFieldsFixture.json_map("misu")
      |> Map.merge(%{
        "level_classes" => ["fighter"],
        "inventory" => [
          %{
            "concept_type" => "item",
            "concept_id" => "rope",
            "fields" => %{},
            "source" => "background:soldier",
            "granted" => true
          }
        ],
        "decisions" => [
          %{
            "scope" => "background:soldier",
            "choice" => "bond",
            "selection" => nil,
            "text" => "Loyal",
            "apply" => false
          }
        ]
      })
      |> Map.update!("metadata", &Map.put(&1, "rule_system_version", "0.0.1"))
      |> Jason.encode!()
      |> Character.from_json!()

    character = %{character | linked_characters: %{"form" => character}}

    restored = round_trip(character)

    assert restored == character
    assert all_unknown_fields(restored) |> Enum.all?(&(&1 == %{}))
  end

  defp all_unknown_fields(%Character{} = c) do
    [c.unknown_fields, c.metadata.unknown_fields] ++
      Enum.map(c.decisions ++ c.effects ++ c.inventory ++ c.applied_concepts, & &1.unknown_fields) ++
      for(
        entry <- c.applied_concepts,
        duration <- entry.durations || [],
        object <- [duration | duration.ends_on] ++ List.wrap(duration.time_left),
        do: object.unknown_fields
      ) ++
      Enum.map(
        c.pending_choice_slots ++ Map.values(c.resource_usage),
        &Map.get(&1, :unknown_fields, %{})
      ) ++
      Enum.flat_map(Map.values(c.linked_characters), &all_unknown_fields/1)
  end

  test "unknown fields don't change evaluation" do
    system = AppliedFixture.system!()
    json_map = UnknownFieldsFixture.json_map("misu")
    plain = json_map |> Jason.encode!() |> Character.from_json!()

    with_unknowns =
      json_map |> UnknownFieldsFixture.add_unknowns() |> Jason.encode!() |> Character.from_json!()

    assert with_unknowns != plain

    {_effects, resolved} = Characters.resolved_state!(system, plain)
    assert {_effects, ^resolved} = Characters.resolved_state!(system, with_unknowns)
  end
end
