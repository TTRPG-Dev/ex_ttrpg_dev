defmodule ExTTRPGDev.CLI.SerializerTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @system %LoadedSystem{
    concept_metadata: %{{"feat", "alert"} => %{"name" => "Alert"}}
  }

  describe "serialize_resolutions/2" do
    test "names a concept selection from the system's metadata" do
      resolution = %{
        name: "Feat",
        concept_type: "feat",
        selection_id: "alert",
        rolled_value: nil,
        method: nil,
        earned_at_level: 4
      }

      assert [
               %{
                 name: "Feat",
                 selection_id: "alert",
                 selection_name: "Alert",
                 rolled_value: nil,
                 method: nil,
                 earned_at_level: 4
               }
             ] = Serializer.serialize_resolutions([resolution], @system)
    end

    test "leaves the selection name empty for a rolled value" do
      resolution = %{
        name: "Hit Points",
        concept_type: nil,
        selection_id: nil,
        rolled_value: 7,
        method: "roll",
        earned_at_level: 2
      }

      assert [%{selection_name: nil, rolled_value: 7, method: "roll"}] =
               Serializer.serialize_resolutions([resolution], @system)
    end
  end
end
