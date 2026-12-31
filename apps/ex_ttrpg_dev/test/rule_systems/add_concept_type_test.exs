defmodule ExTTRPGDev.RuleSystems.AddConceptTypeTest do
  # Not async: points the global store root at a fresh directory per test.
  use ExUnit.Case
  import ExUnit.CaptureLog
  alias ExTTRPGDev.RuleSystem.{Field, RuleModule}
  alias ExTTRPGDev.RuleSystem.Store.FileSystem
  alias ExTTRPGDev.RuleSystems

  @slug "dnd_5e_srd"

  setup do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_act_#{System.unique_integer([:positive])}")
    previous = Application.fetch_env!(:ex_ttrpg_dev, :local_system_configs_path)

    Application.put_env(
      :ex_ttrpg_dev,
      :local_system_configs_path,
      Path.join(dir, "local_system_configs")
    )

    on_exit(fn ->
      Application.put_env(:ex_ttrpg_dev, :local_system_configs_path, previous)
      File.rm_rf!(dir)
    end)

    {:ok, "homebrew"} = RuleSystems.create_system(%{"name" => "Homebrew"})
    :ok
  end

  defp concept_types(slug) do
    {:ok, module} = RuleSystems.fetch_module(slug)
    Enum.map(module.concept_types, &{&1.id, &1.name, &1.display_template})
  end

  test "appends a type with an ID derived from the name" do
    assert {:ok, "feat"} =
             RuleSystems.add_concept_type("homebrew", %{
               "name" => " Feat ",
               "display_template" => "{{name}} (Cost: {{cost}})"
             })

    assert {:ok, "class_feature"} =
             RuleSystems.add_concept_type("homebrew", %{"name" => "Class Feature"})

    assert concept_types("homebrew") == [
             {"feat", "Feat", "{{name}} (Cost: {{cost}})"},
             {"class_feature", "Class Feature", nil}
           ]
  end

  test "omits a blank display template from module.toml" do
    {:ok, "feat"} =
      RuleSystems.add_concept_type("homebrew", %{"name" => "Feat", "display_template" => " "})

    {:ok, source} = FileSystem.fetch("homebrew", "1.0.0")
    assert source.module["concept_type"] == [%{"id" => "feat", "name" => "Feat"}]
  end

  test "concepts of the new type load" do
    {:ok, "feat"} = RuleSystems.add_concept_type("homebrew", %{"name" => "Feat"})

    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        %{
          source
          | concepts: [{"concepts/feats.toml", %{"feat" => %{"alert" => %{"name" => "Alert"}}}}]
        }
      end)

    assert %{"name" => "Alert"} =
             RuleSystems.load_system!("homebrew").concept_metadata[{"feat", "alert"}]
  end

  test "refuses a type whose existing concepts wouldn't load, storing nothing" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        %{source | concepts: [{"concepts/feats.toml", %{"feat" => %{"alert" => 5}}}]}
      end)

    assert {:error,
            {:invalid_update, {:concept_not_a_table, "concepts/feats.toml", "feat", "alert"}}} =
             RuleSystems.add_concept_type("homebrew", %{"name" => "Feat"})

    assert concept_types("homebrew") == []
  end

  test "refuses an ID the system already declares, storing nothing new" do
    {:ok, "feat"} = RuleSystems.add_concept_type("homebrew", %{"name" => "Feat"})

    assert {:error, {:concept_type_exists, "feat"}} =
             RuleSystems.add_concept_type("homebrew", %{"name" => "FEAT!"})

    assert concept_types("homebrew") == [{"feat", "Feat", nil}]
  end

  test "refuses a name whose ID couldn't be used in a formula" do
    for {name, id} <- [{"!!", ""}, {"Über", "über"}, {"ドラゴン", "ドラゴン"}] do
      assert {:error, {:invalid_concept_type_id, ^id}} =
               RuleSystems.add_concept_type("homebrew", %{"name" => name})
    end

    assert concept_types("homebrew") == []
  end

  test "stores the type's fields as its schema" do
    cost = %{"type" => "integer", "min" => 0}

    assert {:ok, "feat"} =
             RuleSystems.add_concept_type("homebrew", %{
               "name" => "Feat",
               "fields" => %{"cost" => cost}
             })

    {:ok, source} = FileSystem.fetch("homebrew", "1.0.0")
    assert source.schemas == %{"feat" => %{"fields" => %{"cost" => cost}}}

    assert {:ok, %{fields: %{"cost" => %Field{type: :integer, min: 0}}}} =
             RuleSystems.concept_type(RuleSystems.load_system!("homebrew"), "feat")
  end

  test "drops nil settings at any depth, as not given" do
    assert {:ok, "feat"} =
             RuleSystems.add_concept_type("homebrew", %{
               "name" => "Feat",
               "fields" => %{
                 "cost" => %{"type" => "integer", "label" => nil, "min" => 0},
                 "rank" => %{"type" => "enum", "values" => ["low", nil, "high"]},
                 "extra" => %{
                   "type" => "table",
                   "fields" => %{"note" => %{"type" => "string", "required" => nil}}
                 },
                 "unused" => nil
               }
             })

    {:ok, source} = FileSystem.fetch("homebrew", "1.0.0")

    assert source.schemas["feat"]["fields"] == %{
             "cost" => %{"type" => "integer", "min" => 0},
             "rank" => %{"type" => "enum", "values" => ["low", "high"]},
             "extra" => %{"type" => "table", "fields" => %{"note" => %{"type" => "string"}}}
           }
  end

  test "writes no schema for fields that are all nil" do
    {:ok, "feat"} =
      RuleSystems.add_concept_type("homebrew", %{"name" => "Feat", "fields" => %{"cost" => nil}})

    {:ok, source} = FileSystem.fetch("homebrew", "1.0.0")
    assert source.schemas == %{}
  end

  test "a nil type is a missing type, storing nothing" do
    assert {:error, {:invalid_update, {:invalid_schema, messages}}} =
             RuleSystems.add_concept_type("homebrew", %{
               "name" => "Feat",
               "fields" => %{"cost" => %{"type" => nil}}
             })

    assert messages == [~s|schemas/feat.toml: field "cost": missing required key "type"|]
    assert concept_types("homebrew") == []
  end

  test "writes no schema for empty fields" do
    {:ok, "feat"} =
      RuleSystems.add_concept_type("homebrew", %{"name" => "Feat", "fields" => %{}})

    {:ok, source} = FileSystem.fetch("homebrew", "1.0.0")
    assert source.schemas == %{}
  end

  test "refuses fields the load refuses, with every mistake, storing nothing" do
    assert {:error, {:invalid_update, {:invalid_schema, messages}}} =
             RuleSystems.add_concept_type("homebrew", %{
               "name" => "Feat",
               "fields" => %{"cost" => %{"type" => "money"}, "level" => %{"type" => "integer"}}
             })

    assert messages == [
             ~s|schemas/feat.toml: field "cost": unknown type "money" (expected one of: string, integer, number, boolean, dice, enum, concept, list, table)|,
             ~s|schemas/feat.toml: field "level" is a structural key, which the library reads itself|
           ]

    assert concept_types("homebrew") == []
  end

  describe "a level field" do
    @circle %{"circle" => %{"type" => "integer", "min" => 1}}

    test "is stored as the type's level_field" do
      assert {:ok, "ritual"} =
               RuleSystems.add_concept_type("homebrew", %{
                 "name" => "Ritual",
                 "level_field" => " circle ",
                 "fields" => @circle
               })

      {:ok, module} = RuleSystems.fetch_module("homebrew")
      assert %{"ritual" => "circle"} = RuleModule.level_fields(module)
    end

    test "left blank is omitted" do
      assert {:ok, "ritual"} =
               RuleSystems.add_concept_type("homebrew", %{
                 "name" => "Ritual",
                 "level_field" => " "
               })

      {:ok, module} = RuleSystems.fetch_module("homebrew")
      assert RuleModule.level_fields(module) == %{}
    end

    test "must be an integer field of the type, storing nothing" do
      for {fields, problem} <- [
            {nil, "isn't a field of ritual"},
            {%{"circle" => %{"type" => "string"}},
             "is a string field of ritual; a level field must be an integer"}
          ] do
        assert RuleSystems.add_concept_type("homebrew", %{
                 "name" => "Ritual",
                 "level_field" => "circle",
                 "fields" => fields
               }) ==
                 {:error,
                  {:invalid_update,
                   {:unknown_field_reference,
                    [~s|module.toml: ritual's level_field "circle" #{problem}|]}}}

        assert concept_types("homebrew") == []
      end
    end

    test "must be a string" do
      assert {:error, {:invalid_concept_type, {:not_a_string, "level_field", 3}}} =
               RuleSystems.add_concept_type("homebrew", %{"name" => "Ritual", "level_field" => 3})
    end
  end

  test "refuses bad fields" do
    for {fields, reason} <- [
          {%{}, {:missing_required_key, "name"}},
          {%{"name" => "  "}, {:missing_required_key, "name"}},
          {%{"name" => "Feat", "id" => "x"}, {:unknown_key, "id"}},
          {%{"name" => 7}, {:not_a_string, "name", 7}},
          {%{"name" => "Feat", "fields" => ["cost"]}, {:not_a_table, "fields", ["cost"]}},
          {%{"name" => "Feat", "fields" => %{level: %{"type" => "integer"}}},
           {:not_a_string_key, "fields", :level}},
          {%{
             "name" => "Feat",
             "fields" => %{"cost" => %{"type" => "table", "fields" => %{level: %{}}}}
           }, {:not_a_string_key, "fields", :level}}
        ] do
      assert {:error, {:invalid_concept_type, ^reason}} =
               RuleSystems.add_concept_type("homebrew", fields)
    end
  end

  test "a refused field key stores nothing" do
    assert {:error, {:invalid_concept_type, {:not_a_string_key, "fields", :level}}} =
             RuleSystems.add_concept_type("homebrew", %{
               "name" => "Feat",
               "fields" => %{level: %{"type" => "integer"}}
             })

    assert concept_types("homebrew") == []
    assert {:ok, _} = RuleSystems.load_system("homebrew")
  end

  test "refuses unknown and non-modifiable systems" do
    assert {:error, {:not_configured, "nope"}} =
             RuleSystems.add_concept_type("nope", %{"name" => "Feat"})

    capture_log(fn ->
      assert {:error, {:not_modifiable, :clone_required}} =
               RuleSystems.add_concept_type(@slug, %{"name" => "Feat"})
    end)
  end
end
