defmodule ExTTRPGDev.RuleSystem.AppliedNodesTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureLog

  alias ExTTRPGDev.RuleSystem.{Evaluator, Graph, Loader, Node, Source}
  alias ExTTRPGDevTest.AppliedFixture

  defp load_modified(modify), do: AppliedFixture.load_modified(modify)

  describe "synthesized nodes" do
    test "every concept of an appliable type gets level and applied nodes" do
      {:ok, data} = Loader.load(AppliedFixture.path())

      for id <- ~w(poisoned raging exhaustion empowered) do
        assert %Node{type: :accumulator, base: "0"} = data.nodes[{"condition", id, "level"}]

        assert %Node{type: :formula, formula: formula} = data.nodes[{"condition", id, "applied"}]
        assert formula == "condition('#{id}').level >= 1"
      end

      refute Map.has_key?(data.nodes, {"background", "soldier", "level"})
      refute Map.has_key?(data.nodes, {"resource", "rages", "applied"})
    end

    test "they resolve to not applied without contributions" do
      system = AppliedFixture.system!()
      resolved = Evaluator.evaluate!(system, %{{"ability", "strength", "score"} => 10}, [])

      assert resolved[{"condition", "exhaustion", "level"}] == 0
      assert resolved[{"condition", "exhaustion", "applied"}] == false
    end

    test "a when condition reading them adds no cycle" do
      {:ok, data} = Loader.load(AppliedFixture.path())
      assert {:ok, built} = Graph.build(data)

      assert Elixir.Graph.edge(
               built.graph,
               {"condition", "exhaustion", "level"},
               {"character_trait", "speed", "feet"}
             )
    end

    test "authoring a reserved field fails the load" do
      for field <- ~w(level applied) do
        assert {:error, {:reserved_applied_field, ref}} =
                 load_modified(fn dir ->
                   AppliedFixture.append_conditions(dir, """
                   [condition.poisoned.#{field}]
                   type = "accumulator"
                   base = "0"
                   """)
                 end)

        assert ref == "condition('poisoned').#{field}"
      end
    end

    test "no nodes are added for a system without appliable types" do
      {{:ok, data}, _log} =
        with_log(fn ->
          load_modified(fn dir ->
            AppliedFixture.replace_in(
              dir,
              "module.toml",
              ~s(appliable_concept_types = ["condition"]),
              ""
            )

            AppliedFixture.replace_in(
              dir,
              "concepts/conditions.toml",
              ~s|when = "condition('exhaustion').level >= 2"|,
              ""
            )
          end)
        end)

      refute Map.has_key?(data.nodes, {"condition", "poisoned", "level"})
    end
  end

  describe "levels" do
    test "must be a positive integer" do
      for bad <- ["0", "-1", ~s("6"), "1.5"] do
        assert {:error, {:invalid_levels, message}} =
                 load_modified(fn dir ->
                   AppliedFixture.replace_in(
                     dir,
                     "concepts/conditions.toml",
                     "levels = 6",
                     "levels = #{bad}"
                   )
                 end)

        assert message =~ "condition('exhaustion').levels"
      end
    end

    test "is warned about outside an appliable type" do
      log =
        capture_log(fn ->
          {:ok, _} =
            load_modified(fn dir ->
              AppliedFixture.replace_in(
                dir,
                "concepts/core.toml",
                ~s(name = "Soldier"),
                ~s|name = "Soldier"\nlevels = 2|
              )
            end)
        end)

      assert log =~ ~s{"levels" on "background" concept(s)}
    end
  end

  describe "contributions to the synthesized nodes" do
    test "a contributes entry fails the build" do
      {:ok, data} =
        load_modified(fn dir ->
          AppliedFixture.replace_in(
            dir,
            "concepts/core.toml",
            ~s(name = "Soldier"),
            ~s|name = "Soldier"\ncontributes = [{target = "condition('raging').level", value = 1}]|
          )
        end)

      assert {:error, {:applied_field_contribution, message}} = Graph.build(data)
      assert message =~ "background('soldier') contributes to condition('raging').level"
    end

    test "a choice's contributes_field fails the build" do
      {:ok, data} =
        load_modified(fn dir ->
          AppliedFixture.replace_in(
            dir,
            "concepts/core.toml",
            ~s(name = "Soldier"),
            """
            name = "Soldier"
            [background.soldier.choices.state]
            type = "condition"
            contributes_field = "applied"
            contributes_value = 1
            """
          )
        end)

      assert {:error, {:applied_field_contribution, message}} = Graph.build(data)
      assert message =~ "background('soldier').choices.state"
    end
  end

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

  describe "resource_action applies" do
    defp build_with_rage(applies) do
      {:ok, data} =
        load_modified(fn dir ->
          AppliedFixture.replace_in(
            dir,
            "concepts/resources.toml",
            ~s|applies = {type = "condition", id = "raging"}\n\n[resource_action.battle_cry]|,
            "applies = #{applies}\n\n[resource_action.battle_cry]"
          )
        end)

      Graph.build(data)
    end

    test "loads a valid applies" do
      assert {:ok, _} = build_with_rage(~s|{type = "condition", id = "exhaustion", level = 6}|)
    end

    test "rejects a bad applies" do
      for {applies, expected} <- [
            {~s|{type = "background", id = "soldier"}|, "appliable_concept_types"},
            {~s|{type = "condition", id = "charmed"}|, "isn't a declared concept"},
            {~s|{type = "condition", id = "exhaustion"}|, "level is required"},
            {~s|{type = "condition", id = "exhaustion", level = 7}|, "within 1..6"},
            {~s|{type = "condition", id = "raging", level = 1}|, "has no levels"},
            {~s|{type = "condition", id = "raging", for = 3}|, "unknown keys: for"},
            {~s|"raging"|, "must be a table of type and id"}
          ] do
        assert {:error, {:invalid_resource_action, message}} = build_with_rage(applies)
        assert message =~ "resource_action('rage').applies"
        assert message =~ expected
      end
    end

    test "an action needs restores or applies" do
      {:ok, data} =
        load_modified(fn dir ->
          AppliedFixture.replace_in(
            dir,
            "concepts/resources.toml",
            ~s|applies = {type = "condition", id = "raging"}\n\n[resource_action.battle_cry]|,
            "\n[resource_action.battle_cry]"
          )
        end)

      assert {:error, {:invalid_resource_action, message}} = Graph.build(data)
      assert message =~ "resource_action('rage') needs restores, applies, or both"
    end
  end
end
