defmodule ExTTRPGDev.RuleSystem.ResourceNodesTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias ExTTRPGDev.RuleSystem.{Evaluator, Graph, Loader, Node}
  alias ExTTRPGDevTest.ResourcesFixture

  test "every resource gets max, used and current nodes" do
    {:ok, data} = Loader.load(ResourcesFixture.path())

    assert %Node{type: :formula, formula: "character_trait('character_level').level"} =
             data.nodes[{"resource", "hit_dice", "max"}]

    assert %Node{type: :accumulator, base: "0"} = data.nodes[{"resource", "hit_dice", "used"}]
    assert %Node{type: :resource_current} = data.nodes[{"resource", "hit_dice", "current"}]
  end

  test "an integer max becomes a constant formula" do
    {:ok, data} = Loader.load(ResourcesFixture.path())

    assert %Node{type: :formula, formula: "1"} = data.nodes[{"resource", "second_wind", "max"}]
  end

  test "only resources with temporary = true get a temporary node" do
    {:ok, data} = Loader.load(ResourcesFixture.path())

    assert %Node{type: :accumulator, base: "0"} =
             data.nodes[{"resource", "hit_points", "temporary"}]

    refute Map.has_key?(data.nodes, {"resource", "hit_dice", "temporary"})
  end

  test "current is max minus used, never below zero" do
    {:ok, data} = Loader.load(ResourcesFixture.path())
    {:ok, built} = Graph.build(data)
    generated = %{{"ability", "constitution", "score"} => 10}
    used = &[%ExTTRPGDev.RuleSystem.Effect{target: {"resource", "hit_points", "used"}, value: &1}]

    {:ok, resolved} = Evaluator.evaluate(built, generated, used.(5))
    assert resolved[{"resource", "hit_points", "current"}] == 15

    {:ok, resolved} = Evaluator.evaluate(built, generated, used.(25))
    assert resolved[{"resource", "hit_points", "current"}] == 0
  end

  test "current depends on the resource's max and used nodes" do
    {:ok, data} = Loader.load(ResourcesFixture.path())
    {:ok, built} = Graph.build(data)

    for field <- ~w(max used) do
      assert Elixir.Graph.edge(
               built.graph,
               {"resource", "hit_points", field},
               {"resource", "hit_points", "current"}
             )
    end
  end

  test "current depends on the max's own dependencies" do
    {:ok, data} = Loader.load(ResourcesFixture.path())
    {:ok, built} = Graph.build(data)

    assert Elixir.Graph.edge(
             built.graph,
             {"character_trait", "max_hit_points", "points"},
             {"resource", "hit_points", "max"}
           )

    assert Elixir.Graph.edge(
             built.graph,
             {"resource", "hit_points", "max"},
             {"resource", "hit_points", "current"}
           )
  end

  for field <- ~w(max used current temporary) do
    @field field

    test "authoring a #{field} node on a resource fails the load" do
      result =
        ResourcesFixture.load_modified(fn dir ->
          # second_wind's `max = 1` already holds the max key, so a max
          # node replaces it rather than joining it.
          {from, to} =
            if @field == "max",
              do: {"max = 1\n", "max.formula = \"1\"\n"},
              else: {"max = 1\n", "max = 1\n#{@field}.formula = \"1\"\n"}

          ResourcesFixture.replace_in(dir, "concepts/resources.toml", from, to)
        end)

      assert result == {:error, {:reserved_resource_field, "resource('second_wind').#{@field}"}}
    end
  end

  test "a resource without a max fails the load" do
    result =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(dir, "concepts/resources.toml", "max = 1\n", "")
      end)

    assert {:error, {:invalid_resource, message}} = result
    assert message =~ "resource('second_wind').max"
  end

  test "a negative max fails the load" do
    result =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(dir, "concepts/resources.toml", "max = 1\n", "max = -1\n")
      end)

    assert {:error, {:invalid_resource, _}} = result
  end

  test "a non-boolean temporary fails the load" do
    result =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(
          dir,
          "concepts/resources.toml",
          "temporary = true",
          "temporary = \"yes\""
        )
      end)

    assert {:error, {:invalid_resource, message}} = result
    assert message =~ "resource('hit_points').temporary"
  end

  describe "resource keys on other concept types" do
    test "warn that they're ignored" do
      log =
        capture_log(fn ->
          ResourcesFixture.load_modified(fn dir ->
            ResourcesFixture.replace_in(
              dir,
              "concepts/core.toml",
              "[character_trait.max_hit_points]\n",
              "[character_trait.max_hit_points]\nmax = 3\nduring = [\"short_rest\"]\n"
            )
          end)
        end)

      assert log =~ ~s("max" on "character_trait" concept(s\))
      assert log =~ ~s(only "resource" concepts read it)
      assert log =~ ~s("during" on "character_trait" concept(s\))
      assert log =~ ~s(only "resource_action" concepts read it)
    end

    test "don't warn on their own types" do
      log = capture_log(fn -> Loader.load(ResourcesFixture.path()) end)

      refute log =~ ~s(only "resource" concepts read it)
      refute log =~ ~s(only "resource_action" concepts read it)
    end

    test "don't warn when the system claims the key as custom metadata" do
      log =
        capture_log(fn ->
          ResourcesFixture.load_modified(fn dir ->
            ResourcesFixture.replace_in(
              dir,
              "module.toml",
              "version = \"0.0.1\"\n",
              "version = \"0.0.1\"\ncustom_metadata_keys = [\"max\"]\n"
            )

            ResourcesFixture.replace_in(
              dir,
              "concepts/core.toml",
              "[character_trait.max_hit_points]\n",
              "[character_trait.max_hit_points]\nmax = 3\n"
            )
          end)
        end)

      refute log =~ ~s("max" on "character_trait" concept(s\))
    end
  end
end
