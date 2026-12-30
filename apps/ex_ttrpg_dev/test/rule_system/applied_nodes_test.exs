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

    # The keys only appliable concepts take go too, since they'd fail the
    # load anywhere else.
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

            for file <- ~w(concepts/conditions.toml concepts/timed_conditions.toml) do
              path = Path.join(dir, file)

              path
              |> File.read!()
              |> String.replace(~r/^(levels|ends_on|reduced_on|lasts) = .*\n/m, "")
              |> then(&File.write!(path, &1))
            end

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

    test "fails the load outside an appliable type" do
      assert load_modified(fn dir ->
               AppliedFixture.replace_in(
                 dir,
                 "concepts/core.toml",
                 ~s(name = "Soldier"),
                 ~s|name = "Soldier"\nlevels = 2|
               )
             end) ==
               {:error,
                {:invalid_metadata,
                 [
                   ~s|background.soldier: "levels" is read only on concepts of an appliable_concept_types type|
                 ]}}
    end
  end

  describe "ends_on and reduced_on" do
    defp build_with_conditions(toml) do
      {:ok, data} = load_modified(&AppliedFixture.append_conditions(&1, toml))
      Graph.build(data)
    end

    test "load when they name declared events" do
      assert {:ok, _} =
               build_with_conditions("""
               [condition.doomed]
               ends_on = ["long_rest", {event = "long_rest", after = 3}]

               [condition.weary]
               levels = 3
               reduced_on = [{event = "long_rest", amount = 1}]
               ends_on = []
               """)
    end

    test "a bad ends_on fails the build" do
      for {ends_on, expected} <- [
            {~s|"long_rest"|, "must be a list"},
            {~s|["dawn"]|, ~s("dawn", which isn't a declared event)},
            {~s|[{event = "dawn", after = 1}]|, ~s("dawn", which isn't a declared event)},
            {~s|[{event = "long_rest", after = 0}]|, "positive integer after"},
            {~s|[{event = "long_rest"}]|, "positive integer after"},
            {~s|[{event = "long_rest", after = 1, amount = 1}]|, "positive integer after"},
            {~s|[1]|, "must be an event ID"}
          ] do
        assert {:error, {:invalid_ends_on, message}} =
                 build_with_conditions("[condition.doomed]\nends_on = #{ends_on}")

        assert message =~ "condition('doomed').ends_on"
        assert message =~ expected
      end
    end

    test "a bad reduced_on fails the build" do
      for {reduced_on, expected} <- [
            {~s|{event = "long_rest", amount = 1}|, "must be a list"},
            {~s|["long_rest"]|, "{event, amount}"},
            {~s|[{event = "long_rest", amount = 0}]|, "positive integer amount"},
            {~s|[{event = "long_rest", after = 1}]|, "positive integer amount"},
            {~s|[{event = "dawn", amount = 1}]|, ~s("dawn", which isn't a declared event)}
          ] do
        assert {:error, {:invalid_reduced_on, message}} =
                 build_with_conditions(
                   "[condition.weary]\nlevels = 3\nreduced_on = #{reduced_on}"
                 )

        assert message =~ "condition('weary').reduced_on"
        assert message =~ expected
      end
    end

    test "reduced_on needs levels" do
      assert {:error, {:invalid_reduced_on, message}} =
               build_with_conditions("""
               [condition.doomed]
               reduced_on = [{event = "long_rest", amount = 1}]
               """)

      assert message =~ "condition('doomed').reduced_on is set, but the concept has no levels"
    end

    test "fail the load outside an appliable type" do
      assert load_modified(fn dir ->
               AppliedFixture.replace_in(
                 dir,
                 "concepts/core.toml",
                 ~s(name = "Soldier"),
                 ~s|name = "Soldier"\nends_on = ["long_rest"]\nreduced_on = []|
               )
             end) ==
               {:error,
                {:invalid_metadata,
                 [
                   ~s|background.soldier: "ends_on" is read only on concepts of an appliable_concept_types type|,
                   ~s|background.soldier: "reduced_on" is read only on concepts of an appliable_concept_types type|
                 ]}}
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
  end

  describe "selecting an appliable concept" do
    defp build_modified(modify) do
      {:ok, data} = load_modified(modify)
      Graph.build(data)
    end

    defp build_with_soldier(toml) do
      build_modified(fn dir ->
        AppliedFixture.replace_in(dir, "concepts/core.toml", ~s(name = "Soldier"), toml)
      end)
    end

    test "through a choice fails the build" do
      assert {:error, {:appliable_concept_selected, message}} =
               build_with_soldier("""
               name = "Soldier"
               [background.soldier.choices.state]
               type = "condition"
               options = ["raging"]
               """)

      assert message =~ ~s{background('soldier').choices.state selects a "condition" concept}
    end

    test "through a progression fails the build" do
      assert {:error, {:appliable_concept_selected, message}} =
               build_with_soldier("""
               name = "Soldier"
               [character_progression.rage_boon]
               type = "condition"
               """)

      assert message =~ "character_progression('rage_boon')"
    end

    test "through a table entry fails the build" do
      assert {:error, {:appliable_concept_selected, message}} =
               build_with_soldier("""
               name = "Soldier"
               [table.moods]
               dice = "1d2"
               entries = ["calm", {type = "condition", id = "raging"}]
               """)

      assert message =~ "table('moods').entries"
    end

    test "through an instantiable concept's decisions fails the build" do
      assert {:error, {:appliable_concept_selected, message}} =
               build_with_soldier("""
               name = "Soldier"
               decisions = [{choice = "condition", selection = "raging"}]
               [background.soldier.fixed_values]
               "ability('strength').score" = 10
               """)

      assert message =~ "background('soldier').decisions"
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

      assert {:ok, _} =
               build_with_rage(
                 ~s|{type = "condition", id = "raging", ends_on = [{event = "turn_end", after = 10}]}|
               )

      assert {:ok, _} =
               build_with_rage(
                 ~s|{type = "condition", id = "raging", lasts = {amount = 1, unit = "minute"}}|
               )

      assert {:ok, _} =
               build_with_rage(~s|{type = "condition", id = "exhaustion", add_levels = -1}|)
    end

    test "rejects a bad applies" do
      for {applies, expected} <- [
            {~s|{type = "background", id = "soldier"}|, "appliable_concept_types"},
            {~s|{type = "condition", id = "charmed"}|, "isn't a declared concept"},
            {~s|{type = "condition", id = "exhaustion"}|, "needs level or add_levels"},
            {~s|{type = "condition", id = "exhaustion", level = 1, add_levels = 1}|,
             "sets level and add_levels"},
            {~s|{type = "condition", id = "exhaustion", add_levels = 0}|,
             "add_levels must be a non-zero integer"},
            {~s|{type = "condition", id = "raging", add_levels = 1}|, "has no levels"},
            {~s|{type = "condition", id = "exhaustion", level = 7}|, "within 1..6"},
            {~s|{type = "condition", id = "raging", level = 1}|, "has no levels"},
            {~s|{type = "condition", id = "raging", for = 3}|, "unknown keys: for"},
            {~s|{type = "condition", id = "raging", ends_on = ["dawn"]}|,
             ~s(ends_on names "dawn", which isn't a declared event)},
            {~s|{type = "condition", id = "raging", ends_on = "turn_end"}|,
             "ends_on must be a list"},
            {~s|{type = "condition", id = "raging", lasts = {amount = 1, unit = "day"}}|,
             ~s(lasts names "day", which isn't a declared time_unit)},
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
