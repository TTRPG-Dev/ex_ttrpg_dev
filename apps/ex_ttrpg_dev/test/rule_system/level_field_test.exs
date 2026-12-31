defmodule ExTTRPGDev.RuleSystem.LevelFieldTest do
  # A concept type's level_field: what option filters and an inventory
  # preparation compare a concept's level with.
  use ExUnit.Case, async: true
  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDev.RuleSystem.InventoryRules.{PreparationConfig, TypeConfig}
  alias ExTTRPGDev.RuleSystem.RuleModule
  alias ExTTRPGDev.RuleSystem.RuleModule.ConceptType
  alias ExTTRPGDev.RuleSystem.Source
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @module %{"name" => "Test", "slug" => "test", "version" => "0.0.1"}

  @spells %{
    {"spell", "fire_bolt"} => %{"spell_level" => 0},
    {"spell", "magic_missile"} => %{"spell_level" => 1},
    {"spell", "fireball"} => %{"spell_level" => 3},
    {"spell", "unlevelled"} => %{}
  }

  defp system(level_field) do
    %LoadedSystem{
      concept_metadata: @spells,
      module: %RuleModule{concept_types: [%ConceptType{id: "spell", level_field: level_field}]}
    }
  end

  describe "[[concept_type]] level_field" do
    test "is read onto the concept type, and listed by type" do
      {:ok, module} =
        RuleModule.from_map(%{
          "module" => @module,
          "concept_type" => [
            %{"id" => "spell", "level_field" => "spell_level"},
            %{"id" => "feat"}
          ]
        })

      assert [%ConceptType{level_field: "spell_level"}, %ConceptType{level_field: nil}] =
               module.concept_types

      assert RuleModule.level_fields(module) == %{"spell" => "spell_level"}
    end

    test "must be a string" do
      assert RuleModule.from_map(%{
               "module" => @module,
               "concept_type" => [%{"id" => "spell", "level_field" => 3}]
             }) == {:error, {:invalid_level_field, "spell", 3}}
    end
  end

  test "a choice's filter level compares the type's level field" do
    choice = %{"type" => "spell", "filter" => %{"level" => 0}}

    assert Characters.sub_choice_options(system("spell_level"), choice) ==
             ["fire_bolt", "unlevelled"]

    assert Characters.sub_choice_options(
             system("spell_level"),
             put_in(choice["filter"]["level"], 1)
           ) ==
             ["magic_missile"]
  end

  test "a progression's level filters compare the type's level field" do
    exact = %{"type" => "spell", "filter" => %{"level" => 1}}

    ranged = %{
      "type" => "spell",
      "filter" => %{"min_level" => 1, "max_level_node" => "character_trait('caster').max_level"}
    }

    resolved = %{{"character_trait", "caster", "max_level"} => 3}

    assert Characters.concept_options(exact, system("spell_level"), MapSet.new(), %{}) ==
             ["magic_missile"]

    assert Characters.concept_options(ranged, system("spell_level"), MapSet.new(), resolved) ==
             ["fireball", "magic_missile"]
  end

  describe "a preparation's level_field" do
    defp rules(level_field) do
      %InventoryRules{
        types: %{
          "spell" => %TypeConfig{preparation: %PreparationConfig{level_field: level_field}},
          "equipment" => %TypeConfig{}
        }
      }
    end

    test "defaults to its inventory type's" do
      %{types: types} = InventoryRules.with_level_fields(rules(nil), %{"spell" => "spell_level"})
      assert types["spell"].preparation.level_field == "spell_level"
      assert types["equipment"].preparation == nil
    end

    test "is kept when named" do
      %{types: types} =
        InventoryRules.with_level_fields(rules("circle"), %{"spell" => "spell_level"})

      assert types["spell"].preparation.level_field == "circle"
    end
  end

  describe "loading" do
    # A system of classes, spells and progressions. `spell_type` is added to
    # the spell [[concept_type]], `spell_fields` is the spell schema and
    # `concepts` are its concepts, after a level 0 and a level 1 spell, and
    # `prep` is merged into the spell preparation.
    defp load(spell_type, spell_fields, concepts \\ %{}, prep \\ %{}) do
      Loader.load_source(%Source{
        module: %{
          "module" => @module,
          "concept_type" => [
            %{"id" => "class"},
            Map.put(spell_type, "id", "spell"),
            %{"id" => "character_progression"}
          ]
        },
        inventory_rules: %{
          "inventory_type" => %{
            "spell" => %{
              "activate_command" => "prepare",
              "activation_field" => "prepared",
              "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
              "preparation" => Map.merge(%{"mode_field" => "prep_mode"}, prep)
            }
          }
        },
        schemas: %{
          "class" => %{"fields" => %{"prep_mode" => %{"type" => "string"}}},
          "spell" => %{"fields" => spell_fields}
        },
        concepts: [
          {"concepts/all.toml",
           Map.merge(
             %{
               "spell" => %{
                 "light" => Map.take(%{"spell_level" => 0}, Map.keys(spell_fields)),
                 "sleep" => Map.take(%{"spell_level" => 1}, Map.keys(spell_fields))
               }
             },
             concepts
           )}
        ]
      })
    end

    @level %{"spell_level" => %{"type" => "integer"}}
    @named %{"level_field" => "spell_level"}

    @filtered %{
      "class" => %{
        "wizard" => %{
          "choices" => %{"cantrip" => %{"type" => "spell", "filter" => %{"level" => 0}}}
        }
      },
      "character_progression" => %{
        "wizard_spells" => %{
          "type" => "spell",
          "filter" => %{"min_level" => 1, "max_level_node" => "1"}
        }
      }
    }

    test "a type's level field fills in its preparation's" do
      assert {:ok, data} = load(@named, @level, @filtered)
      assert data.inventory_rules.types["spell"].preparation.level_field == "spell_level"
    end

    test "a preparation comparing levels needs a level field" do
      max = %{"max_level_field" => "max_spell_level"}

      assert load(%{}, @level, %{}, max) ==
               {:error,
                {:unknown_field_reference,
                 [
                   "inventory_rules.toml: spell preparation's max_level_field compares " <>
                     "spell's level, but neither the preparation nor spell (module.toml) " <>
                     "names a level_field"
                 ]}}

      assert {:ok, _} = load(@named, @level, %{}, max)
      assert {:ok, _} = load(%{}, @level, %{}, Map.put(max, "level_field", "spell_level"))
    end

    test "a type's level_field must be an integer field of its schema" do
      for {fields, field, problem} <- [
            {@level, "spell_lvl", "isn't a field of spell"},
            {@level, "level", "isn't a field of spell"},
            {%{"spell_level" => %{"type" => "number"}}, "spell_level",
             "is a number field of spell; a level field must be an integer"}
          ] do
        assert {:error, {:unknown_field_reference, messages}} =
                 load(%{"level_field" => field}, fields)

        assert ~s|module.toml: spell's level_field "#{field}" #{problem}| in messages
      end
    end

    test "a level filter matching no level 0 concept of a type without a level_field fails the load" do
      filtered =
        @filtered
        |> put_in(["class", "wizard", "choices", "cantrip", "filter", "level"], 2)
        |> put_in(["character_progression", "wizard_cantrips"], %{
          "type" => "spell",
          "filter" => %{"level" => 0}
        })

      assert load(%{}, @level, filtered) ==
               {:error,
                {:unknown_field_reference,
                 [
                   "character_progression('wizard_spells'): filter min_level = 1 matches no " <>
                     "spell: spell names no level_field (module.toml), so every spell is level 0",
                   "class('wizard').choices.cantrip: filter level = 2 matches no spell: spell " <>
                     "names no level_field (module.toml), so every spell is level 0"
                 ]}}
    end

    # A progression earns slots level by level only with max_level_node, so
    # one offering a type without levels (skills, feats) needs it.
    test "a level filter matching level 0 needs no level field" do
      filtered = %{
        "class" => %{
          "wizard" => %{
            "choices" => %{"cantrip" => %{"type" => "spell", "filter" => %{"level" => 0}}}
          }
        },
        "character_progression" => %{
          "bonus_spells" => %{
            "type" => "spell",
            "filter" => %{"min_level" => 0, "max_level_node" => "1"}
          }
        }
      }

      assert {:ok, _} = load(%{}, @level, filtered)
    end

    test "a concept's level is refused: nothing reads it" do
      assert load(@named, @level, %{"class" => %{"wizard" => %{"level" => 1}}}) ==
               {:error,
                {:invalid_metadata,
                 [
                   ~s|class.wizard: "level" is read by nothing: a concept's level is the | <>
                     "field its type names as level_field (module.toml)"
                 ]}}
    end
  end
end
