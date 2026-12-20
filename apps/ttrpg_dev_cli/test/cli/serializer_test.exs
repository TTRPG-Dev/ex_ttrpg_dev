defmodule ExTTRPGDev.CLI.SerializerTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.CLI.Test.{AppliedSystem, GrantsSystem, TablesSystem}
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

    # Raised below the server's rescue boundary, which sends it as the
    # command's error message.
    test "raises with the protocol message for a character that can't be evaluated", %{
      system: system
    } do
      character = %{TablesSystem.acolyte() | generated_values: %{}}

      assert_raise RuntimeError, ~r/^the character can't be evaluated: /, fn ->
        Serializer.serialize_character(system, character, nil, :default)
      end
    end
  end

  describe "serialize_character/4 with appliable concepts" do
    setup do
      {:ok, system: AppliedSystem.system!()}
    end

    defp condition_ids(sheet) do
      refute Enum.any?(sheet.concept_types, &(&1.id == "condition"))
      for %{concept_type: "condition", concept_id: id} <- sheet.applied, do: id
    end

    test "lists only the conditions applied to the character, in their own section",
         %{system: system} do
      character = AppliedSystem.soldier()

      assert condition_ids(Serializer.serialize_character(system, character, nil, :default)) ==
               []

      {:ok, poisoned} = Characters.apply_concept(system, character, "condition", "poisoned")

      assert condition_ids(Serializer.serialize_character(system, poisoned, nil, :default)) ==
               ["poisoned"]
    end
  end

  describe "serialize_character/4 with granted concepts" do
    test "lists only the features granted to the character" do
      system = GrantsSystem.system!()

      feature_ids = fn level ->
        sheet =
          Serializer.serialize_character(system, GrantsSystem.barbarian(level), nil, :default)

        case Enum.find(sheet.concept_types, &(&1.id == "feature")) do
          nil -> []
          type -> Enum.map(type.concepts, & &1.id)
        end
      end

      assert feature_ids.(1) == ["rage", "unarmored_defense"]
      assert feature_ids.(3) == ["fast_movement", "rage", "unarmored_defense"]
    end
  end

  describe "pending table choices" do
    setup do
      {:ok, system: TablesSystem.system!()}
    end

    test "a builder sub-choice lists its table's rows instead of options", %{system: system} do
      assert [bond, boon] =
               Serializer.serialize_concept_sub_choices(
                 "background",
                 "acolyte",
                 TablesSystem.acolyte(),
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

    test "a builder sub-choice offers only options its gate allows", %{system: system} do
      gated = fn gate ->
        put_in(system.concept_metadata[{"background", "acolyte"}]["choices"]["drill"], %{
          "type" => "ability",
          "required" => true,
          "option_available_when" => gate
        })
      end

      drill_options = fn system ->
        "background"
        |> Serializer.serialize_concept_sub_choices("acolyte", TablesSystem.acolyte(), system)
        |> Enum.find(&(&1.id == "drill"))
        |> Map.fetch!(:options)
      end

      assert [%{id: "strength"}] = drill_options.(gated.("ability(option).total >= 0"))
      assert [] = drill_options.(gated.("ability(option).total > 100"))
    end

    # A half-built character may not evaluate yet (here, with no rolled
    # score). Its concept's choices are still listed, unless one is gated
    # and so needs the nodes.
    test "a builder sub-choice list doesn't need the character to evaluate", %{
      system: system
    } do
      unevaluable = %{TablesSystem.acolyte() | generated_values: %{}}

      assert ["bond", "boon"] =
               "background"
               |> Serializer.serialize_concept_sub_choices("acolyte", unevaluable, system)
               |> Enum.map(& &1.id)

      gated =
        put_in(system.concept_metadata[{"background", "acolyte"}]["choices"]["drill"], %{
          "type" => "ability",
          "required" => true,
          "option_available_when" => "ability(option).total >= 0"
        })

      assert_raise RuntimeError, ~r/^the character can't be evaluated: /, fn ->
        Serializer.serialize_concept_sub_choices("background", "acolyte", unevaluable, gated)
      end
    end

    # pending_choices/3 lists an optional choice too; the builder asks only
    # required ones, in the shape it always has (#344).
    test "a builder sub-choice list leaves out optional choices", %{system: system} do
      with_drill = fn required ->
        put_in(system.concept_metadata[{"background", "acolyte"}]["choices"]["drill"], %{
          "type" => "ability",
          "required" => required
        })
      end

      ids = fn system ->
        "background"
        |> Serializer.serialize_concept_sub_choices("acolyte", TablesSystem.acolyte(), system)
        |> Enum.map(& &1.id)
      end

      assert ids.(with_drill.(false)) == ["bond", "boon"]
      assert ids.(with_drill.(true)) == ["bond", "boon", "drill"]

      drill =
        "background"
        |> Serializer.serialize_concept_sub_choices(
          "acolyte",
          TablesSystem.acolyte(),
          with_drill.(true)
        )
        |> Enum.find(&(&1.id == "drill"))

      assert drill |> Map.keys() |> Enum.sort() ==
               [:count, :id, :name, :options, :scope_id, :scope_type, :type]

      assert Enum.map(drill.options, & &1.id) == ["strength"]
    end

    test "a pending table choice names its table and rows", %{system: system} do
      pick = %Decision{
        scope: {"character_progression", "feat_pick"},
        choice: "choice_1",
        selection: "storied"
      }

      character = TablesSystem.acolyte([pick])
      {_effects, resolved} = Characters.resolved_state!(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)

      # The acolyte's own table choices are pending too; this is the feat's.
      serialized = Serializer.serialize_choices_list(choices, system, :default)
      entry = Enum.find(serialized, &(&1[:scope_type] == "feat"))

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

  describe "pc_available = false" do
    setup do
      {:ok, system: TablesSystem.system!()}
    end

    defp unavailable(system, key),
      do: put_in(system.concept_metadata[key]["pc_available"], false)

    test "keeps a concept out of the building choices", %{system: system} do
      assert [%{concept_type: "background", concepts: [%{id: "acolyte"}]}] =
               Serializer.serialize_building_choices(system)

      assert [%{concept_type: "background", concepts: []}] =
               system
               |> unavailable({"background", "acolyte"})
               |> Serializer.serialize_building_choices()
    end

    test "keeps a concept out of a builder sub-choice's options", %{system: system} do
      system =
        put_in(system.concept_metadata[{"background", "acolyte"}]["choices"]["drill"], %{
          "type" => "ability",
          "required" => true
        })

      drill_options = fn system ->
        "background"
        |> Serializer.serialize_concept_sub_choices("acolyte", TablesSystem.acolyte(), system)
        |> Enum.find(&(&1.id == "drill"))
        |> Map.fetch!(:options)
      end

      assert [%{id: "strength"}] = drill_options.(system)
      assert [] = drill_options.(unavailable(system, {"ability", "strength"}))
    end
  end

  describe "a concept attributed but not applied" do
    test "adds nothing to the sheet's lists, nor do the answers under it" do
      srd = ExTTRPGDev.RuleSystems.load_system!("dnd_5e_srd")
      {:ok, horse} = Characters.instantiate(srd, "creature", "riding_horse")

      lists_for = fn apply ->
        decisions =
          horse.decisions ++
            [
              %Decision{scope: nil, choice: "race", selection: "elf", apply: apply},
              %Decision{scope: {"race", "elf"}, choice: "subrace", selection: "high_elf"},
              %Decision{scope: {"race", "high_elf"}, choice: "extra_language", selection: "giant"}
            ]

        srd
        |> Serializer.serialize_character(%{horse | decisions: decisions}, "horse", :default)
        |> Map.fetch!(:character_lists)
        |> Map.new(&{&1.label, &1.items})
      end

      assert %{"Languages" => [_, _, _], "Skill Proficiencies" => [_]} = lists_for.(true)
      assert lists_for.(false) == %{}
    end

    test "shows as the character's choice, marked attributed" do
      srd = ExTTRPGDev.RuleSystems.load_system!("dnd_5e_srd")
      {:ok, horse} = Characters.instantiate(srd, "creature", "riding_horse")

      choices_for = fn apply ->
        elf = %Decision{scope: nil, choice: "race", selection: "elf", apply: apply}

        Serializer.serialize_character(
          srd,
          %{horse | decisions: horse.decisions ++ [elf]},
          "horse",
          :default
        ).choices
      end

      assert %{type_name: "Race", value: "Elf", attributed: true} in choices_for.(false)
      assert %{type_name: "Race", value: "Elf"} in choices_for.(true)
      assert %{type_name: "Challenge Rating", value: "1/4"} in choices_for.(false)
    end
  end

  describe "text answers" do
    setup do
      {:ok, system: TablesSystem.system!()}
    end

    test "follow the building choices on the sheet, named by their choice", %{system: system} do
      bond = %Decision{
        scope: {"background", "acolyte"},
        choice: "bond",
        selection: nil,
        text: "I seek to preserve a sacred text."
      }

      # Its concept isn't active, so this one isn't shown.
      stray = %Decision{scope: {"feat", "storied"}, choice: "bond", selection: nil, text: "x"}

      character = TablesSystem.acolyte([bond, stray])

      assert %{
               choices: [
                 %{type_name: "Background", value: "Acolyte"},
                 %{type_name: "bond", value: "I seek to preserve a sacred text."}
               ]
             } = Serializer.serialize_character(system, character, nil, :default)
    end

    test "are reported by random resolution" do
      resolution = %{
        name: "Bond",
        concept_type: nil,
        selection_id: nil,
        text: "I seek to preserve a sacred text.",
        rolled_value: nil,
        method: nil,
        earned_at_level: nil
      }

      assert [%{text: "I seek to preserve a sacred text.", selection_name: nil}] =
               Serializer.serialize_resolutions([resolution], @system)
    end
  end
end
