defmodule ExTTRPGDev.RuleSystem.InventoryRulesTest do
  use ExUnit.Case, async: true
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDev.RuleSystem.InventoryRules.FieldSchema
  alias ExTTRPGDevTest.RollsFixture

  defp minimal_map do
    %{
      "inventory_type" => %{
        "equipment" => %{
          "activate_command" => "equip",
          "deactivate_command" => "unequip",
          "activation_field" => "equipped",
          "schema" => %{
            "equipped" => %{"type" => "boolean", "default" => false},
            "condition" => %{"type" => "float", "default" => 1.0, "min" => 0.0, "max" => 1.0},
            "charges" => %{"type" => "integer", "default" => 0, "min" => 0},
            "quality" => %{
              "type" => "enum",
              "default" => "common",
              "values" => ["poor", "common", "good", "masterwork"]
            }
          }
        }
      }
    }
  end

  test "from_map/1 parses inventoriable types" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert InventoryRules.inventoriable?(rules, "equipment")
    refute InventoryRules.inventoriable?(rules, "language")
  end

  test "from_map/1 parses boolean field schema" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())

    assert %FieldSchema{type: :boolean, default: false} =
             rules.types["equipment"].schema["equipped"]
  end

  test "from_map/1 parses float field schema with range" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())

    assert %FieldSchema{type: :float, default: 1.0, min: 0.0, max: 1.0} =
             rules.types["equipment"].schema["condition"]
  end

  test "from_map/1 parses integer field schema with min" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())

    assert %FieldSchema{type: :integer, default: 0, min: 0, max: nil} =
             rules.types["equipment"].schema["charges"]
  end

  test "from_map/1 parses enum field schema with values" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())

    assert %FieldSchema{
             type: :enum,
             default: "common",
             values: ["poor", "common", "good", "masterwork"]
           } = rules.types["equipment"].schema["quality"]
  end

  test "from_map/1 returns error for unknown field type" do
    map = %{
      "inventory_type" => %{
        "equipment" => %{"schema" => %{"foo" => %{"type" => "uuid", "default" => "abc"}}}
      }
    }

    assert {:error, {:unknown_field_type, "uuid"}} = InventoryRules.from_map(map)
  end

  test "from_map/1 short-circuits on first field error when multiple fields are invalid" do
    map = %{
      "inventory_type" => %{
        "equipment" => %{
          "schema" => %{
            "foo" => %{"type" => "uuid", "default" => ""},
            "bar" => %{"type" => "xml", "default" => ""}
          }
        }
      }
    }

    assert {:error, {:unknown_field_type, _}} = InventoryRules.from_map(map)
  end

  test "from_map/1 with empty map returns empty rules" do
    assert {:ok, rules} = InventoryRules.from_map(%{})
    refute InventoryRules.inventoriable?(rules, "equipment")
  end

  test "default_fields/2 returns map of field names to defaults for a type" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())

    assert InventoryRules.default_fields(rules, "equipment") == %{
             "equipped" => false,
             "condition" => 1.0,
             "charges" => 0,
             "quality" => "common"
           }
  end

  test "default_fields/2 returns empty map for unknown type" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert InventoryRules.default_fields(rules, "spell") == %{}
  end

  test "type_schema/2 returns schema for a type" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    schema = InventoryRules.type_schema(rules, "equipment")
    assert map_size(schema) == 4
    assert schema["equipped"].type == :boolean
  end

  test "type_schema/2 returns empty map for unknown type" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert InventoryRules.type_schema(rules, "spell") == %{}
  end

  test "type_config/2 returns TypeConfig for a known type" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())

    assert %InventoryRules.TypeConfig{
             activate_command: "equip",
             deactivate_command: "unequip",
             activation_field: "equipped"
           } = InventoryRules.type_config(rules, "equipment")
  end

  test "type_config/2 returns nil for unknown type" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert InventoryRules.type_config(rules, "language") == nil
  end

  test "type_for_activate_command/2 finds type by activate_command" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert {"equipment", config} = InventoryRules.type_for_activate_command(rules, "equip")
    assert config.activate_command == "equip"
  end

  test "type_for_activate_command/2 finds type by deactivate_command" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert {"equipment", _config} = InventoryRules.type_for_activate_command(rules, "unequip")
  end

  test "type_for_activate_command/2 returns nil for unknown verb" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert InventoryRules.type_for_activate_command(rules, "prepare") == nil
  end

  defp spell_type_with_progressions do
    %{
      "inventory_type" => %{
        "spell" => %{
          "activate_command" => "prepare",
          "activation_field" => "prepared",
          "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
          "add_on_progression" => [
            %{"progression" => "cantrips", "auto_activate" => true},
            %{"progression" => "spells_known"}
          ]
        }
      }
    }
  end

  test "from_map/1 parses auto_activate progression config" do
    assert {:ok, rules} = InventoryRules.from_map(spell_type_with_progressions())
    [cantrip_prog, _] = rules.types["spell"].add_on_progression

    assert %InventoryRules.ProgressionConfig{progression: "cantrips", auto_activate: true} =
             cantrip_prog
  end

  test "from_map/1 parses default progression config" do
    assert {:ok, rules} = InventoryRules.from_map(spell_type_with_progressions())
    [_, spells_prog] = rules.types["spell"].add_on_progression

    assert %InventoryRules.ProgressionConfig{progression: "spells_known", auto_activate: false} =
             spells_prog
  end

  test "type_for_progression/2 returns type and config for a matching progression" do
    map = %{
      "inventory_type" => %{
        "spell" => %{
          "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
          "add_on_progression" => [%{"progression" => "spells_known"}]
        }
      }
    }

    assert {:ok, rules} = InventoryRules.from_map(map)
    assert {"spell", prog_config} = InventoryRules.type_for_progression(rules, "spells_known")
    assert prog_config.progression == "spells_known"
  end

  test "type_for_progression/2 returns nil for unknown progression" do
    assert {:ok, rules} = InventoryRules.from_map(minimal_map())
    assert InventoryRules.type_for_progression(rules, "spells_known") == nil
  end

  test "preparation_types/1 returns types with preparation config" do
    map = %{
      "inventory_type" => %{
        "equipment" => %{
          "schema" => %{"equipped" => %{"type" => "boolean", "default" => false}}
        },
        "spell" => %{
          "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
          "preparation" => %{
            "mode_field" => "preparation_mode",
            "activation_mode" => "prepared",
            "pool_field" => "preparation_pool",
            "cap_field" => "preparation_cap",
            "level_field" => "level",
            "max_level_field" => "max_spell_level"
          }
        }
      }
    }

    assert {:ok, rules} = InventoryRules.from_map(map)
    prep_types = InventoryRules.preparation_types(rules)
    assert length(prep_types) == 1
    assert {"spell", _} = hd(prep_types)
  end

  defp preparation_map do
    %{
      "inventory_type" => %{
        "spell" => %{
          "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
          "preparation" => %{
            "mode_field" => "preparation_mode",
            "activation_mode" => "prepared",
            "pool_field" => "preparation_pool",
            "cap_field" => "preparation_cap",
            "level_field" => "level",
            "max_level_field" => "max_spell_level",
            "always_prepared" => %{"metadata_key" => "always_prepared"},
            "auto_activate_when" => %{"class_field" => "preparation_mode", "class_value" => "all"},
            "pool" => %{
              "class_spells" => %{
                "class_filter_field" => "classes",
                "management" => "add_remove"
              },
              "spellbook" => %{
                "scope_type" => "character_progression",
                "scope_id" => "spells_known",
                "management" => "toggle_field"
              }
            }
          }
        }
      }
    }
  end

  test "from_map/1 parses preparation core fields" do
    assert {:ok, rules} = InventoryRules.from_map(preparation_map())
    prep = rules.types["spell"].preparation

    assert %InventoryRules.PreparationConfig{
             mode_field: "preparation_mode",
             activation_mode: "prepared",
             cap_field: "preparation_cap",
             max_level_field: "max_spell_level"
           } = prep
  end

  test "from_map/1 parses preparation always_prepared and auto_activate_when" do
    assert {:ok, rules} = InventoryRules.from_map(preparation_map())
    prep = rules.types["spell"].preparation

    assert prep.always_prepared_metadata_key == "always_prepared"
    assert prep.auto_activate_when_field == "preparation_mode"
    assert prep.auto_activate_when_value == "all"
  end

  test "from_map/1 parses preparation pool configs" do
    assert {:ok, rules} = InventoryRules.from_map(preparation_map())
    prep = rules.types["spell"].preparation

    assert %InventoryRules.PoolConfig{class_filter_field: "classes", management: :add_remove} =
             prep.pools["class_spells"]

    assert %InventoryRules.PoolConfig{
             scope_type: "character_progression",
             scope_id: "spells_known",
             management: :toggle_field
           } = prep.pools["spellbook"]
  end

  test "from_map/1 refuses a preparation naming the replaced max_level_node" do
    map =
      update_in(
        preparation_map(),
        ["inventory_type", "spell", "preparation"],
        &(&1
          |> Map.delete("max_level_field")
          |> Map.put("max_level_node", ["character_trait", "max_spell_level", "level"]))
      )

    assert {:error, {:invalid_preparation, message}} = InventoryRules.from_map(map)
    assert message =~ "preparation.max_level_node is no longer read"
  end

  test "from_map/1 returns error for unknown pool management strategy" do
    map = %{
      "inventory_type" => %{
        "spell" => %{
          "schema" => %{"prepared" => %{"type" => "boolean", "default" => false}},
          "preparation" => %{
            "mode_field" => "preparation_mode",
            "activation_mode" => "prepared",
            "pool_field" => "preparation_pool",
            "cap_field" => "preparation_cap",
            "level_field" => "level",
            "max_level_field" => "max_spell_level",
            "pool" => %{
              "bad_pool" => %{"management" => "some_unknown_strategy"}
            }
          }
        }
      }
    }

    assert {:error, {:unknown_pool_management, "some_unknown_strategy"}} =
             InventoryRules.from_map(map)
  end

  describe "max_active" do
    defp with_field(field_map, type_extra \\ %{}) do
      %{
        "inventory_type" => %{
          "equipment" =>
            Map.merge(
              %{
                "activation_field" => "equipped",
                "schema" => %{
                  "equipped" => %{"type" => "boolean", "default" => false},
                  "attuned" => field_map
                }
              },
              type_extra
            )
        }
      }
    end

    test "a boolean field's formula is parsed, and a whole number becomes one" do
      field = %{"type" => "boolean", "default" => false, "max_active" => "3"}
      assert {:ok, rules} = InventoryRules.from_map(with_field(field))
      assert InventoryRules.max_active(rules, "equipment", "attuned") == "3"

      field = %{field | "max_active" => 2}
      assert {:ok, rules} = InventoryRules.from_map(with_field(field))
      assert InventoryRules.max_active(rules, "equipment", "attuned") == "2"
    end

    test "a field without one, or an unknown field or type, has none" do
      field = %{"type" => "boolean", "default" => false}
      assert {:ok, rules} = InventoryRules.from_map(with_field(field))
      assert InventoryRules.max_active(rules, "equipment", "attuned") == nil
      assert InventoryRules.max_active(rules, "equipment", "missing") == nil
      assert InventoryRules.max_active(rules, "spell", "attuned") == nil
    end

    test "is refused on a field that isn't boolean" do
      field = %{"type" => "integer", "default" => 0, "max_active" => "3"}

      assert {:error, {:invalid_max_active, "attuned: max_active is only for boolean fields"}} =
               InventoryRules.from_map(with_field(field))
    end

    test "is refused when neither a string nor a whole number" do
      for cap <- [-1, 2.5, true] do
        field = %{"type" => "boolean", "default" => false, "max_active" => cap}

        assert {:error, {:invalid_max_active, "attuned: max_active must be" <> _}} =
                 InventoryRules.from_map(with_field(field))
      end
    end

    test "is refused on the activation field of a type with preparation or add_on_progression" do
      capped = %{"type" => "boolean", "default" => false, "max_active" => "3"}

      map = fn extra ->
        %{
          "inventory_type" => %{
            "spell" =>
              Map.merge(
                %{"activation_field" => "prepared", "schema" => %{"prepared" => capped}},
                extra
              )
          }
        }
      end

      assert {:ok, _} = InventoryRules.from_map(map.(%{}))

      assert {:error, {:invalid_max_active, "prepared: max_active isn't allowed" <> _}} =
               InventoryRules.from_map(
                 map.(%{"add_on_progression" => [%{"progression" => "cantrips"}]})
               )

      assert {:error, {:invalid_max_active, "prepared: max_active isn't allowed" <> _}} =
               InventoryRules.from_map(map.(%{"preparation" => %{"mode_field" => "mode"}}))
    end

    test "validate/2 checks each formula parses and reads existing nodes" do
      nodes = %{{"character_trait", "attunement", "slots"} => %{}}

      check = fn cap ->
        field = %{"type" => "boolean", "default" => false, "max_active" => cap}
        {:ok, rules} = InventoryRules.from_map(with_field(field))
        InventoryRules.validate(rules, nodes)
      end

      assert check.("character_trait('attunement').slots + 1") == :ok

      assert check.("3 +") ==
               {:error,
                {:invalid_max_active,
                 "equipment.attuned: max_active \"3 +\" doesn't parse: unexpected end of formula"}}

      assert check.("character_trait('attunement').missing") ==
               {:error,
                {:invalid_max_active,
                 "equipment.attuned: max_active reads character_trait('attunement').missing, " <>
                   "which isn't a node"}}
    end

    test "a cap reading a missing node fails the load" do
      {:ok, data} =
        RollsFixture.load_modified(fn dir ->
          RollsFixture.append(dir, "inventory_rules.toml", """
          [inventory_type.weapon.schema.attuned]
          type = "boolean"
          default = false
          max_active = "ability('dexterity').missing"
          """)
        end)

      assert {:error, {:invalid_max_active, "weapon.attuned: max_active reads" <> _}} =
               Graph.build(data)
    end
  end

  describe "validate_required_fields/2" do
    defp check_required(field, type \\ "equipment") do
      {:ok, rules} =
        InventoryRules.from_map(%{
          "inventory_type" => %{
            "equipment" => %{
              "schema" => %{
                "attuned" => %{"type" => "boolean", "default" => false},
                "charges" => %{"type" => "integer", "default" => 0}
              }
            }
          }
        })

      InventoryRules.validate_required_fields(rules, %{
        {type, "cloak"} => %{"requires_field" => field},
        {type, "rope"} => %{"name" => "Rope"}
      })
    end

    test "accepts a boolean field of the concept's inventory type" do
      assert check_required("attuned") == :ok
    end

    test "refuses a field that isn't boolean, isn't in the schema or isn't a name" do
      assert check_required("charges") ==
               {:error,
                {:invalid_requires_field,
                 "equipment('cloak').requires_field names \"charges\", which isn't a boolean field"}}

      assert check_required("cursed") ==
               {:error,
                {:invalid_requires_field,
                 "equipment('cloak').requires_field names \"cursed\", " <>
                   "which isn't a field of equipment items"}}

      assert {:error, {:invalid_requires_field, "equipment('cloak').requires_field must be" <> _}} =
               check_required(true)
    end

    test "refuses it on a concept that isn't of an inventory type" do
      assert check_required("attuned", "feat") ==
               {:error,
                {:invalid_requires_field,
                 "feat('cloak').requires_field is only for concepts of an inventory type, " <>
                   "and feat isn't one"}}
    end

    test "a bad one fails the load" do
      {:ok, data} =
        RollsFixture.load_modified(fn dir ->
          RollsFixture.append(dir, "concepts/core.toml", """
          [weapon.flame_tongue]
          name = "Flame Tongue"
          requires_field = "attuned"
          """)
        end)

      assert {:error,
              {:invalid_requires_field, "weapon('flame_tongue').requires_field names" <> _}} =
               Graph.build(data)
    end
  end

  describe "items that would start over a cap" do
    defp capped_rules(default \\ false) do
      InventoryRules.from_map(%{
        "inventory_type" => %{
          "equipment" => %{
            "schema" => %{
              "attuned" => %{"type" => "boolean", "default" => default, "max_active" => "3"},
              "equipped" => %{"type" => "boolean", "default" => false}
            }
          }
        }
      })
    end

    test "a capped field may not default to true" do
      assert {:error, {:invalid_max_active, "attuned: max_active" <> _}} = capped_rules(true)
    end

    test "starting equipment may not set a capped field to true" do
      {:ok, rules} = capped_rules()

      check = fn fields ->
        InventoryRules.validate_starting_equipment(rules, %{
          {"background", "noble"} => %{
            "starting_equipment" => [
              %{"type" => "equipment", "id" => "rope"},
              %{"type" => "equipment", "id" => "ring", "fields" => fields}
            ]
          },
          {"background", "urchin"} => %{"name" => "Urchin"}
        })
      end

      assert check.(%{"attuned" => false, "equipped" => true}) == :ok

      assert check.(%{"attuned" => true}) ==
               {:error,
                {:invalid_starting_equipment,
                 "background('noble').starting_equipment sets equipment('ring').attuned, " <>
                   "which has a max_active cap; an item starts with it false and is " <>
                   "set true through Characters.set_item_field/5"}}
    end

    test "starting equipment over a cap fails the load" do
      {:ok, data} =
        RollsFixture.load_modified(fn dir ->
          RollsFixture.append(dir, "inventory_rules.toml", """
          [inventory_type.weapon.schema.attuned]
          type = "boolean"
          default = false
          max_active = "3"
          """)

          File.write!(Path.join(dir, "concepts/noble.toml"), """
          [background.noble]
          name = "Noble"
          starting_equipment = [{type = "weapon", id = "dagger", fields = {attuned = true}}]
          """)
        end)

      assert {:error, {:invalid_starting_equipment, "background('noble')" <> _}} =
               Graph.build(data)
    end
  end
end
