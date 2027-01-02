defmodule ExTTRPGDev.RuleSystem.FieldRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Field, FieldRules, Loader, RuleModule, Source}

  doctest FieldRules

  @declared MapSet.new(~w(equipment damage_type spell rolling_method))

  defp parse(fields, type_id \\ "equipment") do
    FieldRules.parse_schemas(%{type_id => %{"fields" => fields}}, @declared)
  end

  defp schema_errors(fields, type_id \\ "equipment") do
    {:error, {:invalid_schema, errors}} = parse(fields, type_id)
    errors
  end

  # The metadata errors for `concepts` (`%{{type, id} => meta}`) against
  # an equipment schema of `fields`.
  defp metadata_errors(fields, concepts) do
    data = %{nodes: %{}, concept_metadata: concepts}

    case FieldRules.check(data, rule_module(fields)) do
      :ok -> []
      {:error, {:invalid_metadata, errors}} -> errors
    end
  end

  defp equipment(meta), do: %{{"equipment", "sword"} => meta}

  # A system declaring @declared's types, with an equipment schema of
  # `fields`.
  defp rule_module(fields) do
    {:ok, by_type} = parse(fields)

    concept_types =
      for id <- Enum.sort(@declared),
          do: %RuleModule.ConceptType{id: id, fields: Map.get(by_type, id, %{})}

    %RuleModule{slug: "test", concept_types: concept_types}
  end

  describe "parse_schemas/2" do
    test "parses every field type, with its keys" do
      assert {:ok, %{"equipment" => fields}} =
               parse(%{
                 "label" => %{"type" => "string", "label" => "Label", "required" => true},
                 "count" => %{"type" => "integer", "min" => 0, "max" => 10},
                 "weight" => %{"type" => "number", "min" => 0.5},
                 "magic" => %{"type" => "boolean"},
                 "damage" => %{"type" => "dice"},
                 "category" => %{"type" => "enum", "values" => ["weapon", "armor"]},
                 "damage_type" => %{"type" => "concept", "concept_type" => "damage_type"},
                 "tags" => %{"type" => "list", "of" => %{"type" => "string"}},
                 "cost" => %{
                   "type" => "table",
                   "fields" => %{"amount" => %{"type" => "integer", "required" => true}}
                 }
               })

      assert fields["label"] == %Field{type: :string, label: "Label", required: true}
      assert fields["count"] == %Field{type: :integer, min: 0, max: 10}
      assert fields["weight"] == %Field{type: :number, min: 0.5}
      assert fields["magic"] == %Field{type: :boolean}
      assert fields["damage"] == %Field{type: :dice}
      assert fields["category"] == %Field{type: :enum, values: ["weapon", "armor"]}
      assert fields["damage_type"] == %Field{type: :concept, concept_type: "damage_type"}
      assert fields["tags"] == %Field{type: :list, of: %Field{type: :string}}

      assert fields["cost"] == %Field{
               type: :table,
               fields: %{"amount" => %Field{type: :integer, required: true}}
             }
    end

    test "a schema with no fields parses to none" do
      assert {:ok, %{"equipment" => %{}}} =
               FieldRules.parse_schemas(%{"equipment" => %{}}, @declared)
    end

    test "refuses a schema for an undeclared type, or for rolling methods" do
      assert schema_errors(%{}, "potion") == [
               ~s|schemas/potion.toml: no concept type "potion" is declared in module.toml|
             ]

      assert schema_errors(%{}, "rolling_method") == [
               "schemas/rolling_method.toml: rolling methods have fixed keys, so they take no schema"
             ]
    end

    test "refuses a field named for a structural key" do
      assert schema_errors(%{"level" => %{"type" => "integer"}}) == [
               ~s|schemas/equipment.toml: field "level" is a structural key, which the library reads itself|
             ]
    end

    test "refuses unknown keys of a schema and of a field" do
      assert {:error, {:invalid_schema, errors}} =
               FieldRules.parse_schemas(
                 %{"equipment" => %{"fields" => %{}, "extra" => 1}},
                 @declared
               )

      assert errors == [~s|schemas/equipment.toml: unknown key "extra" (a schema takes: fields)|]

      assert schema_errors(%{"weight" => %{"type" => "string", "min" => 0}}) == [
               ~s|schemas/equipment.toml: field "weight": unknown key "min" (a string field takes: type, required, label)|
             ]
    end

    test "refuses a field without a known type" do
      assert schema_errors(%{"a" => %{"label" => "A"}, "b" => %{"type" => "text"}, "c" => 3}) == [
               ~s|schemas/equipment.toml: field "a": missing required key "type"|,
               ~s|schemas/equipment.toml: field "b": unknown type "text" (expected one of: string, integer, number, boolean, dice, enum, concept, list, table)|,
               ~s|schemas/equipment.toml: field "c": expected a table, got: 3|
             ]
    end

    test "refuses bad required, label and bounds" do
      assert schema_errors(%{
               "a" => %{"type" => "integer", "required" => "yes", "label" => 1},
               "b" => %{"type" => "integer", "min" => 1.5},
               "c" => %{"type" => "number", "min" => 5, "max" => 1}
             }) == [
               ~s|schemas/equipment.toml: field "a": required must be true or false, got: "yes"|,
               ~s|schemas/equipment.toml: field "a": label must be a string, got: 1|,
               ~s|schemas/equipment.toml: field "b": min must be an integer, got: 1.5|,
               ~s|schemas/equipment.toml: field "c": min 5 is greater than max 1|
             ]
    end

    test "refuses an enum, concept, list or table missing what it needs" do
      assert schema_errors(%{
               "a" => %{"type" => "enum"},
               "b" => %{"type" => "enum", "values" => ["x", "x"]},
               "c" => %{"type" => "concept"},
               "d" => %{"type" => "concept", "concept_type" => "potion"},
               "e" => %{"type" => "list"},
               "f" => %{"type" => "table"},
               "g" => %{"type" => "table", "fields" => %{}}
             }) == [
               ~s|schemas/equipment.toml: field "a": missing required key "values"|,
               ~s|schemas/equipment.toml: field "b": values must be distinct strings, got: ["x", "x"]|,
               ~s|schemas/equipment.toml: field "c": missing required key "concept_type"|,
               ~s|schemas/equipment.toml: field "d": concept_type "potion" isn't a declared type|,
               ~s|schemas/equipment.toml: field "e": missing required key "of"|,
               ~s|schemas/equipment.toml: field "f": missing required key "fields"|,
               ~s|schemas/equipment.toml: field "g": fields must be a non-empty table, got: %{}|
             ]
    end

    test "refuses a concept field naming rolling methods, which aren't concepts" do
      assert schema_errors(%{
               "method" => %{"type" => "concept", "concept_type" => "rolling_method"}
             }) ==
               [
                 ~s|schemas/equipment.toml: field "method": concept_type can't be "rolling_method": rolling methods aren't concepts a field can name|
               ]
    end

    test "reports mistakes in nested fields with their path" do
      assert schema_errors(%{
               "damages" => %{
                 "type" => "list",
                 "of" => %{
                   "type" => "table",
                   "required" => true,
                   "fields" => %{"dice" => %{"type" => "dicee"}}
                 }
               }
             }) == [
               ~s|schemas/equipment.toml: field "damages".of: unknown key "required" (a table field takes: type, fields)|,
               ~s|schemas/equipment.toml: field "damages".of.fields.dice: unknown type "dicee" (expected one of: string, integer, number, boolean, dice, enum, concept, list, table)|
             ]
    end
  end

  describe "check/2" do
    test "accepts values of every type" do
      assert metadata_errors(
               %{
                 "label" => %{"type" => "string"},
                 "count" => %{"type" => "integer", "min" => 0},
                 "weight" => %{"type" => "number"},
                 "magic" => %{"type" => "boolean"},
                 "damage" => %{"type" => "dice"},
                 "category" => %{"type" => "enum", "values" => ["weapon"]},
                 "damage_type" => %{"type" => "concept", "concept_type" => "damage_type"},
                 "tags" => %{"type" => "list", "of" => %{"type" => "string"}},
                 "cost" => %{"type" => "table", "fields" => %{"amount" => %{"type" => "integer"}}}
               },
               %{
                 {"damage_type", "fire"} => %{},
                 {"equipment", "sword"} => %{
                   "name" => "Sword",
                   "label" => "A sword",
                   "count" => 0,
                   "weight" => 2.5,
                   "magic" => false,
                   "damage" => "1d8+1",
                   "category" => "weapon",
                   "damage_type" => "fire",
                   "tags" => [],
                   "cost" => %{"amount" => 15}
                 }
               }
             ) == []
    end

    test "a dice field takes dice notation or a whole number" do
      fields = %{"damage" => %{"type" => "dice"}}

      for ok <- ["1d8", "d8", "2d6+3", "1", 1, 0] do
        assert metadata_errors(fields, equipment(%{"damage" => ok})) == [], inspect(ok)
      end

      for bad <- ["-1", -1, "1.5", 1.5, "lots"] do
        assert [_] = metadata_errors(fields, equipment(%{"damage" => bad})), inspect(bad)
      end
    end

    test "a number field takes an integer or a float" do
      fields = %{"weight" => %{"type" => "number", "max" => 3}}

      assert metadata_errors(fields, equipment(%{"weight" => 3})) == []
      assert metadata_errors(fields, equipment(%{"weight" => 2.5})) == []

      assert metadata_errors(fields, equipment(%{"weight" => 3.5})) == [
               ~s|equipment.sword: field "weight" is 3.5, expected at most 3|
             ]
    end

    test "names the concept, field and expectation of each wrong value, all together" do
      fields = %{
        "label" => %{"type" => "string"},
        "count" => %{"type" => "integer", "min" => 1},
        "magic" => %{"type" => "boolean"},
        "damage" => %{"type" => "dice"},
        "category" => %{"type" => "enum", "values" => ["simple", "martial"]},
        "damage_type" => %{"type" => "concept", "concept_type" => "damage_type"}
      }

      assert metadata_errors(
               fields,
               equipment(%{
                 "label" => 3,
                 "count" => 0,
                 "magic" => "yes",
                 "damage" => "2d10 + 2",
                 "category" => "exotic",
                 "damage_type" => "slashy"
               })
             ) == [
               ~s|equipment.sword: field "category" is "exotic", expected one of: simple, martial|,
               ~s|equipment.sword: field "count" is 0, expected at least 1|,
               ~s|equipment.sword: field "damage" is "2d10 + 2", expected dice notation (e.g. "2d6+3") or a whole number|,
               ~s|equipment.sword: field "damage_type" names damage_type "slashy", which isn't declared|,
               ~s|equipment.sword: field "label" is 3, expected a string|,
               ~s|equipment.sword: field "magic" is "yes", expected true or false|
             ]
    end

    test "refuses unknown fields, naming the type's, and missing required ones" do
      fields = %{
        "category" => %{"type" => "string", "required" => true},
        "rarity" => %{"type" => "string"}
      }

      assert metadata_errors(fields, equipment(%{"name" => "Sword", "rarty" => "rare"})) == [
               ~s|equipment.sword: unknown field "rarty" (equipment declares: category, rarity)|,
               ~s|equipment.sword: missing required field "category"|
             ]

      assert metadata_errors(%{}, equipment(%{"rarty" => "rare"})) == [
               ~s|equipment.sword: unknown field "rarty" (equipment declares no fields)|
             ]
    end

    test "refuses a structural key where nothing would read it" do
      concepts = %{
        {"equipment", "sword"} => %{
          "max" => 1,
          "multiclass" => %{},
          "levels" => 2,
          "decisions" => [],
          "entries" => []
        },
        {"spell", "light"} => %{"decisions" => [], "fixed_values" => %{}}
      }

      assert metadata_errors(%{}, concepts) == [
               ~s|equipment.sword: "decisions" is read only on a concept with fixed_values|,
               ~s|equipment.sword: "entries" is read only on table concepts|,
               ~s|equipment.sword: "levels" is read only on concepts of an appliable_concept_types type|,
               ~s|equipment.sword: "max" is read only on resource concepts|,
               ~s|equipment.sword: "multiclass" is read only on concepts of a class_concept_type, which the system doesn't declare|
             ]
    end

    test "refuses a hidden that isn't a boolean" do
      concepts = %{
        {"equipment", "sword"} => %{"hidden" => "true"},
        {"equipment", "shield"} => %{"hidden" => true}
      }

      assert metadata_errors(%{}, concepts) == [
               ~s|equipment.sword: "hidden" must be true or false, got: "true"|
             ]
    end

    test "allows a structural key where it's read" do
      module = %{
        rule_module(%{})
        | class_concept_type: "equipment",
          appliable_concept_types: ["spell"]
      }

      data = %{
        nodes: %{},
        concept_metadata: %{
          {"equipment", "sword"} => %{"multiclass" => %{}},
          {"spell", "light"} => %{"levels" => 2}
        }
      }

      assert FieldRules.check(data, module) == :ok
    end

    test "checks a class's multiclass granted lists against the class schema" do
      tools = %{"type" => "list", "of" => %{"type" => "string"}}

      # Tools and armour are granted (character lists collect them); the
      # schema declares tools and hit_die.
      module = %{
        rule_module(%{"tools" => tools, "hit_die" => %{"type" => "dice"}})
        | class_concept_type: "equipment",
          character_lists: [
            %RuleModule.CharacterListCategory{label: "Tools", metadata_key: "tools"},
            %RuleModule.CharacterListCategory{label: "Armour", metadata_key: "armour"}
          ]
      }

      data = %{
        nodes: %{},
        concept_metadata: %{
          {"equipment", "sword"} => %{
            "multiclass" => %{
              "prerequisite" => "true",
              "choices" => [],
              "tools" => "Thieves' Tools",
              "armour" => ["Shield"],
              "hit_die" => "d4"
            }
          }
        }
      }

      assert FieldRules.check(data, module) ==
               {:error,
                {:invalid_metadata,
                 [
                   ~s|equipment.sword: unknown field "multiclass".armour (equipment declares: hit_die, tools)|,
                   ~s|equipment.sword: "multiclass".hit_die is never read: a multiclass table only grants armour, tools|,
                   ~s|equipment.sword: field "multiclass".tools is "Thieves' Tools", expected a list|
                 ]}}
    end

    test "a multiclass table grants nothing when nothing reads a granted list" do
      module = %{
        rule_module(%{"tools" => %{"type" => "list", "of" => %{"type" => "string"}}})
        | class_concept_type: "equipment"
      }

      data = %{
        nodes: %{},
        concept_metadata: %{{"equipment", "sword"} => %{"multiclass" => %{"tools" => []}}}
      }

      assert FieldRules.check(data, module) ==
               {:error,
                {:invalid_metadata,
                 [
                   ~s|equipment.sword: "multiclass".tools is never read: no character list or metadata contribution makes a multiclass table grant anything|
                 ]}}
    end

    test "checks list elements and table keys, with their path" do
      fields = %{
        "damages" => %{
          "type" => "list",
          "of" => %{
            "type" => "table",
            "fields" => %{
              "dice" => %{"type" => "dice", "required" => true},
              "type" => %{"type" => "concept", "concept_type" => "damage_type"}
            }
          }
        }
      }

      assert metadata_errors(
               fields,
               equipment(%{
                 "damages" => [%{"dice" => "1d8"}, %{"type" => "slashy", "colour" => 1}, 3]
               })
             ) == [
               ~s|equipment.sword: unknown field "damages"[1].colour (expected: dice, type)|,
               ~s|equipment.sword: missing required field "damages"[1].dice|,
               ~s|equipment.sword: field "damages"[1].type names damage_type "slashy", which isn't declared|,
               ~s|equipment.sword: field "damages"[2] is 3, expected a table|
             ]

      assert metadata_errors(fields, equipment(%{"damages" => "1d8"})) == [
               ~s|equipment.sword: field "damages" is "1d8", expected a list|
             ]
    end

    test "a type without a schema allows structural keys only" do
      data = %{
        nodes: %{},
        concept_metadata: %{{"spell", "light"} => %{"name" => "Light", "anything" => 1}}
      }

      assert FieldRules.check(data, rule_module(%{})) ==
               {:error,
                {:invalid_metadata,
                 [~s|spell.light: unknown field "anything" (spell declares no fields)|]}}
    end

    test "refuses a schema field that is also a node" do
      data = %{
        nodes: %{{"equipment", "sword", "bonus"} => %{}, {"equipment", "axe", "bonus"} => %{}},
        concept_metadata: %{}
      }

      assert FieldRules.check(data, rule_module(%{"bonus" => %{"type" => "integer"}})) ==
               {:error,
                {:invalid_schema,
                 [
                   ~s|schemas/equipment.toml: field "bonus" is also a node on equipment.axe, equipment.sword|
                 ]}}
    end
  end

  describe "loading a system with schemas" do
    defp source(schemas, concepts) do
      %Source{
        module: %{
          "module" => %{"name" => "Test", "slug" => "test", "version" => "0.0.1"},
          "concept_type" => [
            %{"id" => "equipment", "name" => "Equipment"},
            %{"id" => "spell", "name" => "Spell"}
          ]
        },
        schemas: schemas,
        concepts: [{"concepts/all.toml", concepts}]
      }
    end

    @equipment_schema %{"fields" => %{"weight" => %{"type" => "number", "required" => true}}}

    test "puts each type's fields on its concept type" do
      {:ok, data} =
        Loader.load_source(
          source(%{"equipment" => @equipment_schema}, %{
            "equipment" => %{"sword" => %{"weight" => 3}}
          })
        )

      assert [%{id: "equipment", fields: %{"weight" => %Field{type: :number}}}, %{fields: %{}}] =
               data.module.concept_types

      assert RuleModule.fields_by_type(data.module) == %{
               "equipment" => %{"weight" => %Field{type: :number, required: true}},
               "spell" => %{}
             }
    end

    test "reads a declared table field as data, even with a type key of its own" do
      damage = %{
        "fields" => %{
          "damage" => %{
            "type" => "table",
            "required" => true,
            "fields" => %{"dice" => %{"type" => "dice"}, "type" => %{"type" => "string"}}
          }
        }
      }

      {:ok, data} =
        Loader.load_source(
          source(%{"equipment" => damage}, %{
            "equipment" => %{"club" => %{"damage" => %{"dice" => "1d4", "type" => "bludgeoning"}}}
          })
        )

      assert data.concept_metadata[{"equipment", "club"}]["damage"] ==
               %{"dice" => "1d4", "type" => "bludgeoning"}

      refute Map.has_key?(data.nodes, {"equipment", "club", "damage"})
    end

    test "an undeclared table with a type key is still a node" do
      {:ok, data} =
        Loader.load_source(
          source(%{}, %{
            "equipment" => %{"club" => %{"bonus" => %{"type" => "accumulator", "base" => "0"}}}
          })
        )

      assert Map.has_key?(data.nodes, {"equipment", "club", "bonus"})
    end

    test "fails on a schema that doesn't parse" do
      assert {:error, {:invalid_schema, [_]}} =
               Loader.load_source(source(%{"potion" => %{}}, %{}))
    end

    test "fails on concepts that don't match their type's schema" do
      assert Loader.load_source(
               source(%{"equipment" => @equipment_schema}, %{
                 "equipment" => %{"sword" => %{"weight" => "heavy"}, "axe" => %{}}
               })
             ) ==
               {:error,
                {:invalid_metadata,
                 [
                   ~s|equipment.axe: missing required field "weight"|,
                   ~s|equipment.sword: field "weight" is "heavy", expected a number|
                 ]}}
    end
  end

  describe "fields named by config" do
    @prep_mode %{"prep_mode" => %{"type" => "string"}}
    @classes %{"classes" => %{"type" => "list", "of" => %{"type" => "string"}}}
    @strings %{"type" => "list", "of" => %{"type" => "string"}}

    # A system of classes, equipment, spells and rolls, with a spell
    # inventory preparing by the classes' prep_mode from spells' classes.
    # `schemas` are its class and spell fields, `module` is added to its
    # module.toml and `concepts` are its concepts.
    defp referencing(schemas, module \\ %{}, concepts \\ %{}) do
      Loader.load_source(%Source{
        module:
          Map.merge(
            %{
              "module" => %{"name" => "Test", "slug" => "test", "version" => "0.0.1"},
              "concept_type" =>
                for(id <- ~w(class equipment spell roll), do: %{"id" => id, "name" => id})
            },
            module
          ),
        inventory_rules: %{
          "inventory_type" => %{
            "spell" => %{
              "activate_command" => "prepare",
              "activation_field" => "prepared",
              "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
              "preparation" => %{
                "mode_field" => "prep_mode",
                "pool" => %{
                  "class_spells" => %{
                    "class_filter_field" => "classes",
                    "management" => "add_remove"
                  }
                }
              }
            }
          }
        },
        schemas: Map.new(schemas, fn {type_id, fields} -> {type_id, %{"fields" => fields}} end),
        concepts: [{"concepts/all.toml", concepts}]
      })
    end

    @prepares %{"class" => @prep_mode, "spell" => @classes}

    @contribution %{
      "from_type" => "class",
      "from_field" => "weapon_proficiencies",
      "to_type" => "equipment",
      "to_field" => "is_proficient",
      "value" => 1,
      "label_filters" => [
        %{"label" => "Simple", "filter_field" => "weapon_category", "filter_value" => "simple"}
      ]
    }

    test "a system naming only declared fields loads" do
      schemas = %{
        "class" => Map.merge(@prep_mode, %{"weapon_proficiencies" => @strings}),
        "equipment" => %{"weapon_category" => %{"type" => "string"}},
        "spell" => Map.merge(@classes, %{"languages" => @strings})
      }

      assert {:ok, _} =
               referencing(schemas, %{
                 "character_list" => [%{"label" => "Languages", "metadata_key" => "languages"}],
                 "metadata_contributions" => [@contribution]
               })
    end

    test "a character list may leave metadata_key out" do
      assert {:ok, _} =
               referencing(@prepares, %{
                 "character_list" => [%{"label" => "Feats", "choice_concept_type" => "class"}]
               })
    end

    test "refuses every undeclared field module.toml names" do
      assert referencing(@prepares, %{
               "character_list" => [%{"label" => "Languages", "metadata_key" => "languages"}],
               "metadata_contributions" => [@contribution]
             }) ==
               {:error,
                {:unknown_field_reference,
                 [
                   ~s|module.toml: character_list "Languages" collects "languages", which no concept type's schema declares|,
                   ~s|module.toml: metadata_contributions from class reads "weapon_proficiencies", which isn't a field of class|,
                   ~s|module.toml: metadata_contributions to equipment filters on "weapon_category", which isn't a field of equipment|
                 ]}}
    end

    test "refuses a preparation naming an undeclared field" do
      assert referencing(%{"class" => @classes}) ==
               {:error,
                {:unknown_field_reference,
                 [
                   ~s|inventory_rules.toml: spell preparation's mode_field "prep_mode" is a field of no concept type|,
                   ~s|inventory_rules.toml: spell preparation pool "class_spells" filters on "classes", which isn't a field of spell|
                 ]}}
    end

    test "a preparation's level_field names an integer field of the inventory type" do
      load = fn spell_fields, level_field ->
        Loader.load_source(%Source{
          module: %{
            "module" => %{"name" => "Test", "slug" => "test", "version" => "0.0.1"},
            "concept_type" => [%{"id" => "class"}, %{"id" => "spell"}]
          },
          inventory_rules: %{
            "inventory_type" => %{
              "spell" => %{
                "activate_command" => "prepare",
                "activation_field" => "prepared",
                "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
                "preparation" => %{"mode_field" => "prep_mode", "level_field" => level_field}
              }
            }
          },
          schemas: %{
            "class" => %{"fields" => @prep_mode},
            "spell" => %{"fields" => spell_fields}
          }
        })
      end

      spell_level = %{"spell_level" => %{"type" => "integer"}}

      assert {:ok, _} = load.(spell_level, "spell_level")

      # The structural `level` is a field of no schema.
      for {fields, level_field, problem} <- [
            {spell_level, "spell_lvl", "isn't a field of spell"},
            {%{}, "level", "isn't a field of spell"},
            {%{"spell_level" => %{"type" => "string"}}, "spell_level",
             "is a string field of spell; a level field must be an integer"}
          ] do
        assert load.(fields, level_field) ==
                 {:error,
                  {:unknown_field_reference,
                   [
                     ~s|inventory_rules.toml: spell preparation's level_field "#{level_field}" #{problem}|
                   ]}}
      end
    end

    test "a filter's field_includes and active_in name a list field of the type offered" do
      types = for id <- ~w(class equipment spell roll character_progression), do: %{"id" => id}

      by = fn key, field ->
        %{key => %{"field" => field, "value" => "wizard", "type" => "class"}}
      end

      filtered = fn choice_filter, progression_filter ->
        %{
          "class" => %{
            "wizard" => %{
              "choices" => %{"cantrip" => %{"type" => "spell", "filter" => choice_filter}}
            }
          },
          "character_progression" => %{
            "wizard_spells" => %{"type" => "spell", "filter" => progression_filter}
          }
        }
      end

      schemas = Map.put(@prepares, "spell", Map.put(@classes, "school", %{"type" => "string"}))
      load = &referencing(schemas, %{"concept_type" => types}, &1)

      assert {:ok, _} =
               load.(filtered.(by.("field_includes", "classes"), by.("active_in", "classes")))

      assert load.(filtered.(by.("field_includes", "clases"), by.("field_includes", "school"))) ==
               {:error,
                {:unknown_field_reference,
                 [
                   ~s|character_progression('wizard_spells'): filter field_includes reads "school", a string field of spell, but it matches only a list|,
                   ~s|class('wizard').choices.cantrip: filter field_includes reads "clases", which isn't a field of spell|
                 ]}}

      assert load.(filtered.(%{}, by.("active_in", "clases"))) ==
               {:error,
                {:unknown_field_reference,
                 [
                   ~s|character_progression('wizard_spells'): filter active_in reads "clases", which isn't a field of spell|
                 ]}}
    end

    test "config can't read level, which no concept carries, except a roll from a level node" do
      level_contribution =
        @contribution
        |> Map.put("from_field", "level")
        |> Map.put("label_filters", [
          %{"label" => "One", "filter_field" => "level", "filter_value" => 1}
        ])

      roll = fn node ->
        %{
          "roll" => %{"damage" => %{"target_type" => "equipment", "dice_field" => "level"}},
          "equipment" => %{"club" => node}
        }
      end

      assert referencing(
               @prepares,
               %{
                 "character_list" => [%{"label" => "Levels", "metadata_key" => "level"}],
                 "metadata_contributions" => [level_contribution]
               },
               roll.(%{})
             ) ==
               {:error,
                {:unknown_field_reference,
                 [
                   ~s|module.toml: character_list "Levels" collects "level", which no concept type's schema declares|,
                   ~s|module.toml: metadata_contributions from class reads "level", which isn't a field of class|,
                   ~s|module.toml: metadata_contributions to equipment filters on "level", which isn't a field of equipment|,
                   ~s|roll.damage: dice_field "level" is neither a field of equipment nor a node of one of its concepts|
                 ]}}

      level_node = %{"level" => %{"type" => "accumulator", "base" => "1"}}
      assert {:ok, _} = referencing(@prepares, %{}, roll.(level_node))
    end

    test "a roll's dice_field names a field or a node of its target type" do
      roll = fn field ->
        %{
          "roll" => %{"damage" => %{"target_type" => "equipment", "dice_field" => field}},
          "equipment" => %{"club" => %{"bonus" => %{"type" => "accumulator", "base" => "0"}}}
        }
      end

      assert {:ok, _} = referencing(@prepares, %{}, roll.("bonus"))

      assert {:ok, _} =
               referencing(
                 Map.put(@prepares, "equipment", %{"damages" => %{"type" => "dice"}}),
                 %{},
                 roll.("damages")
               )

      assert referencing(@prepares, %{}, roll.("damages")) ==
               {:error,
                {:unknown_field_reference,
                 [
                   ~s|roll.damage: dice_field "damages" is neither a field of equipment nor a node of one of its concepts|
                 ]}}
    end
  end
end
