defmodule ExTTRPGDev.CLI.SerializerTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.CLI.Test.TablesSystem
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

  describe "serialize_character/4 with table choices" do
    setup do
      {:ok, system: TablesSystem.system!()}
    end

    test "lists a concept a table granted with the concepts of its type", %{system: system} do
      boon = %Decision{scope: {"background", "acolyte"}, choice: "boon", selection: "lucky"}
      character = TablesSystem.acolyte([boon])

      assert %{character_lists: [%{label: "Feats", items: ["Lucky"]}]} =
               Serializer.serialize_character(system, character, nil, :default)
    end
  end

  describe "pending table choices" do
    setup do
      {:ok, system: TablesSystem.system!()}
    end

    test "a builder sub-choice lists its table's rows instead of options", %{system: system} do
      %{decisions: decisions} = TablesSystem.acolyte()

      assert [bond, boon] =
               Serializer.serialize_concept_sub_choices(
                 "background",
                 "acolyte",
                 decisions,
                 system
               )

      assert %{id: "bond", table: "bond", allow_custom_text: true, count: 1} = bond
      refute Map.has_key?(bond, :options)

      # A concept entry reads as the concept's name.
      assert %{
               table: "boon",
               allow_custom_text: false,
               rows: [%{roll: 1, label: "Lucky"}, %{roll: 2, label: "Nothing happens."}]
             } = boon
    end

    test "a pending table choice names its table and rows", %{system: system} do
      pick = %Decision{
        scope: {"character_progression", "feat_pick"},
        choice: "choice_1",
        selection: "storied"
      }

      character = TablesSystem.acolyte([pick])
      {_effects, resolved} = Characters.resolved_state(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)

      assert [entry] = Serializer.serialize_choices_list(choices, system, :default)

      assert %{
               id: "bond",
               scope_type: "feat",
               scope_id: "storied",
               table: "bond",
               allow_custom_text: false,
               rows: [
                 %{roll: 1, label: "I owe my life to the priest who took me in."} | _
               ]
             } = entry

      assert length(entry.rows) == 4
      refute Map.has_key?(entry, :options)
    end
  end
end
