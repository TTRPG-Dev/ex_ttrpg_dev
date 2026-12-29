defmodule ExTTRPGDevTest.UnknownFieldsFixture do
  @moduledoc false
  # Characters as a newer library might save them: every JSON object that
  # can gain fields carries one this version doesn't know.

  # Every collection has an entry, so every kind of object is covered.
  def json_map(slug) do
    %{
      "name" => "Misu",
      "generated_values" => %{"ability:strength:score" => 10},
      "decisions" => [%{"scope" => nil, "choice" => "background", "selection" => "soldier"}],
      "effects" => [%{"target" => "ability:strength:score", "value" => 1}],
      "inventory" => [
        %{"concept_type" => "item", "concept_id" => "rope", "fields" => %{"length" => 50}}
      ],
      "pending_choice_slots" => [
        %{"progression_id" => "feats", "earned_at_level" => 4, "max_level_cap" => nil}
      ],
      "resource_usage" => %{"hit_points" => %{"used" => 2, "temporary" => 0}},
      "applied_concepts" => [
        %{
          "type" => "condition",
          "id" => "poisoned",
          "level" => 1,
          "durations" => [
            %{
              "ends_on" => [%{"event" => "long_rest", "remaining" => 2}],
              "time_left" => %{"remaining" => 60, "unit" => "second"}
            }
          ]
        }
      ],
      "linked_characters" => %{},
      "metadata" => %{
        "slug" => slug,
        "rule_system" => "applied_test",
        "rule_system_version" => "0.0.1"
      }
    }
  end

  # Adds an unknown field to the character, its metadata and every nested
  # entry, valued by where it is, so a test can tell them apart.
  def add_unknowns(json_map) do
    json_map
    |> Map.put("future", "character")
    |> Map.update!("metadata", &Map.put(&1, "future", "metadata"))
    |> update_each("decisions")
    |> update_each("effects")
    |> update_each("inventory")
    |> update_each("pending_choice_slots")
    |> update_each("applied_concepts")
    |> Map.update!("applied_concepts", fn entries ->
      Enum.map(entries, &add_duration_unknowns/1)
    end)
    |> Map.update!("resource_usage", fn usage ->
      Map.new(usage, fn {id, entry} -> {id, Map.put(entry, "future", "resource_usage")} end)
    end)
  end

  defp add_duration_unknowns(entry),
    do: Map.update!(entry, "durations", &Enum.map(&1, fn d -> add_countdown_unknowns(d) end))

  defp add_countdown_unknowns(duration) do
    duration
    |> Map.put("future", "duration")
    |> Map.update!("ends_on", &Enum.map(&1, fn c -> Map.put(c, "future", "countdown") end))
    |> Map.update!("time_left", &Map.put(&1, "future", "time_left"))
  end

  defp update_each(json_map, key),
    do:
      Map.update!(json_map, key, fn entries -> Enum.map(entries, &Map.put(&1, "future", key)) end)

  # The unknown field of each object add_unknowns/1 adds one to.
  def unknowns(json_map) do
    entries =
      for key <-
            ~w(decisions effects inventory pending_choice_slots applied_concepts),
          entry <- json_map[key],
          do: {key, entry["future"]}

    usage = for {id, entry} <- json_map["resource_usage"], do: {id, entry["future"]}

    durations =
      for entry <- json_map["applied_concepts"],
          duration <- entry["durations"],
          object <- [duration, duration["time_left"] | duration["ends_on"]],
          do: {"durations", object["future"]}

    [{"character", json_map["future"]}, {"metadata", json_map["metadata"]["future"]}] ++
      entries ++ usage ++ durations
  end
end
