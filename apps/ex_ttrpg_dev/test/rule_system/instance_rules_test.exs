defmodule ExTTRPGDev.RuleSystem.InstanceRulesTest do
  # Not async: tests here assert what a captured log does or doesn't
  # contain, and capture_log records every process's log lines, so lines
  # other async tests log would leak in and fail them intermittently (as
  # in loader_test.exs).
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias ExTTRPGDev.RuleSystem.{Graph, InstanceRules, Loader}
  alias ExTTRPGDevTest.CreaturesFixture

  # Loads the fixture with `from` replaced by `to` in `file`, and builds
  # the graph.
  defp build_with(file \\ "concepts/creatures.toml", from, to) do
    {:ok, data} =
      CreaturesFixture.load_modified(fn dir ->
        CreaturesFixture.replace_in(dir, file, from, to)
      end)

    Graph.build(data)
  end

  defp wolf_meta, do: CreaturesFixture.system!().concept_metadata[{"creature", "wolf"}]

  test "the fixture's creatures are valid and load without warnings" do
    log =
      capture_log(fn ->
        {:ok, data} = Loader.load(CreaturesFixture.path())
        assert {:ok, _} = Graph.build(data)
      end)

    assert log == ""
  end

  describe "validation" do
    test "fixed_values must be a table" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|fixed_values = {"ability('strength').score" = 12, "ability('dexterity').score" = 15}|,
                 "fixed_values = 12"
               )

      assert message =~ "creature('wolf').fixed_values must be a table"
    end

    test "a key must be a node reference" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(~s|"ability('strength').score" = 12|, ~s|strength = 12|)

      assert message =~ ~s|creature('wolf').fixed_values key "strength" isn't a node reference|
    end

    test "a key must name a generated node" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|"ability('strength').score" = 12|,
                 ~s|"ability('strength').score" = 12, "ability('strength').total" = 12|
               )

      assert message =~ "names ability('strength').total, which isn't a generated node"
    end

    test "a key naming no node at all is refused the same way" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|"ability('strength').score" = 12|,
                 ~s|"ability('strength').score" = 12, "ability('wisdom').score" = 10|
               )

      assert message =~ "names ability('wisdom').score, which isn't a generated node"
    end

    test "a value must be an integer" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|"ability('strength').score" = 12|,
                 ~s|"ability('strength').score" = 12.5|
               )

      assert message =~
               "creature('wolf').fixed_values ability('strength').score must be an integer"
    end

    test "every generated node must have a value, so instantiating never rolls" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(~s|, "ability('dexterity').score" = 15|, "")

      assert message =~
               "creature('wolf').fixed_values leaves out generated node(s) ability('dexterity').score"
    end

    test "a generated node added to the system must be fixed on every creature" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 "concepts/core.toml",
                 "[character_trait.hit_points]",
                 "[ability.luck]\nscore.type = \"generated\"\n\n[character_trait.hit_points]"
               )

      assert message =~ "leaves out generated node(s) ability('luck').score"
    end

    test "decisions must be a list" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|decisions = [{choice = "size", selection = "medium"}]|,
                 ~s|decisions = "medium"|
               )

      assert message =~ "creature('wolf').decisions must be a list"
    end

    test "a decision needs a choice and a selection" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|decisions = [{choice = "size", selection = "medium"}]|,
                 ~s|decisions = [{choice = "size"}]|
               )

      assert message =~ "creature('wolf').decisions[1] must be {choice = type_id"
    end

    test "a decision must select a defined concept" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(
                 ~s|decisions = [{choice = "size", selection = "medium"}]|,
                 ~s|decisions = [{choice = "size", selection = "tiny"}]|
               )

      assert message =~ "creature('wolf').decisions[1] selects size('tiny'), which isn't defined"
    end

    test "a decision's apply must be a boolean" do
      assert {:error, {:invalid_instantiable_concept, message}} =
               build_with(~s|apply = false|, ~s|apply = "no"|)

      assert message =~ ~s|creature('drow').decisions[2] apply must be true or false, got: "no"|
    end

    test "a decision of the class concept type must apply" do
      system = CreaturesFixture.system!()

      assert {:error, {:invalid_instantiable_concept, message}} =
               InstanceRules.validate(system.nodes, system.concept_metadata, "race")

      assert message =~
               "creature('drow').decisions[2] can't set apply = false on race('elf'): " <>
                 "race is the class concept type"

      assert InstanceRules.validate(system.nodes, system.concept_metadata, "size") == :ok
    end

    test "decisions without fixed_values load, with a warning, since nothing reads them" do
      log =
        capture_log(fn ->
          assert {:ok, _} =
                   build_with(
                     "concepts/core.toml",
                     ~s|[background.farmer]\nname = "Farmer"|,
                     ~s|[background.farmer]\nname = "Farmer"\ndecisions = ["spare"]|
                   )
        end)

      assert log =~ ~s|"decisions" on "background" concept(s) without fixed_values|
      assert log =~ "farmer"
      assert log =~ "add \"decisions\" to custom_metadata_keys"
    end

    test "a system that lists decisions in custom_metadata_keys isn't warned" do
      log =
        capture_log(fn ->
          {:ok, data} =
            CreaturesFixture.load_modified(fn dir ->
              CreaturesFixture.replace_in(
                dir,
                "concepts/core.toml",
                ~s|[background.farmer]\nname = "Farmer"|,
                ~s|[background.farmer]\nname = "Farmer"\ndecisions = ["spare"]|
              )

              CreaturesFixture.replace_in(
                dir,
                "module.toml",
                ~s|version = "0.0.1"|,
                ~s|version = "0.0.1"\ncustom_metadata_keys = ["decisions"]|
              )
            end)

          assert {:ok, _} = Graph.build(data)
        end)

      refute log =~ "decisions"
    end

    test "custom_metadata_keys doesn't exempt an instantiable concept's decisions" do
      {:ok, data} =
        CreaturesFixture.load_modified(fn dir ->
          CreaturesFixture.replace_in(
            dir,
            "concepts/creatures.toml",
            ~s|selection = "medium"|,
            ~s|selection = "tiny"|
          )

          CreaturesFixture.replace_in(
            dir,
            "module.toml",
            ~s|version = "0.0.1"|,
            ~s|version = "0.0.1"\ncustom_metadata_keys = ["decisions"]|
          )
        end)

      assert {:error, {:invalid_instantiable_concept, _}} = Graph.build(data)
    end
  end

  describe "readers" do
    test "fixed_values/1 keys values by node" do
      assert InstanceRules.fixed_values(wolf_meta()) == %{
               {"ability", "strength", "score"} => 12,
               {"ability", "dexterity", "score"} => 15
             }
    end

    test "decisions/1 lists the concept's decisions in order" do
      assert InstanceRules.decisions(wolf_meta()) == [{"size", "medium", true}]
    end

    test "decisions/1 reads each decision's apply" do
      drow = CreaturesFixture.system!().concept_metadata[{"creature", "drow"}]

      assert InstanceRules.decisions(drow) == [{"size", "medium", true}, {"race", "elf", false}]
    end

    test "decisions/1 is empty for a concept without any" do
      assert InstanceRules.decisions(%{"fixed_values" => %{}}) == []
    end

    test "instantiable?/1 is whether the concept has fixed_values" do
      assert InstanceRules.instantiable?(wolf_meta())
      refute InstanceRules.instantiable?(%{"name" => "Farmer"})
    end
  end
end
