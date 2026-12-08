defmodule ExTTRPGDev.RuleSystem.AppliedNodesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Loader, Source}

  describe "appliable_concept_types" do
    @module_map %{
      "module" => %{
        "name" => "Test",
        "slug" => "test",
        "version" => "0.0.1",
        "appliable_concept_types" => ["background"]
      },
      "concept_type" => [%{"id" => "background", "name" => "Background"}]
    }

    test "a type chosen at creation can't be appliable" do
      source = %Source{
        module: @module_map,
        character_building: %{"character_choice" => [%{"concept_type" => "background"}]}
      }

      assert {:error,
              {:module_parse_error, {:appliable_concept_type_is_a_character_choice, "background"}}} =
               Loader.build_module(source)
    end

    test "a type not chosen at creation is accepted" do
      assert {:ok, %{appliable_concept_types: ["background"]}} =
               Loader.build_module(%Source{module: @module_map})
    end
  end
end
