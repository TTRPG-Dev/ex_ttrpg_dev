defmodule ExTTRPGDev.RuleSystem.GrantRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, Node}
  alias ExTTRPGDevTest.GrantsFixture

  # Loads the fixture with `toml` appended to its classes file, and builds
  # its graph.
  defp build_with(toml) do
    with {:ok, data} <-
           GrantsFixture.load_modified(fn dir ->
             File.write!(Path.join(dir, "concepts/classes.toml"), "\n" <> toml, [:append])
           end) do
      Graph.build(data)
    end
  end

  defp grants_error(toml) do
    assert {:error, {:invalid_grants, message}} = build_with(toml)
    message
  end

  describe "granted nodes" do
    test "every granted concept gets a granted accumulator, base 0" do
      {:ok, data} = Loader.load(GrantsFixture.path())

      for id <- ~w(rage fast_movement feral_instinct unarmored_defense fighting_style) do
        assert data.nodes[{"feature", id, "granted"}] == %Node{type: :accumulator, base: "0"}
      end

      refute Map.has_key?(data.nodes, {"class", "barbarian", "granted"})
      refute Map.has_key?(data.nodes, {"fighting_style", "archery", "granted"})
    end

    test "authoring one on a granted concept fails the load" do
      assert {:error, {:reserved_granted_field, "feature('rage').granted"}} =
               build_with("""
               [feature.rage.granted]
               type = "accumulator"
               base = "0"
               """)
    end

    test "contributing to one fails the load" do
      assert {:error, {:granted_field_contribution, message}} =
               build_with("""
               [fighting_style.dueling]
               contributes = [{target = "feature('rage').granted", value = 1}]
               """)

      assert message =~ "fighting_style('dueling') contributes to feature('rage').granted"
    end

    test "a when reading the character's level depends on it" do
      {:ok, built} = Graph.build(Loader.load!(GrantsFixture.path()))

      assert Elixir.Graph.edge(
               built.graph,
               {"class", "barbarian", "level"},
               {"feature", "rage", "granted"}
             )
    end
  end

  describe "invalid grants fail the load" do
    test "not a list" do
      assert grants_error("""
             [feature.extra]
             grants = "rage"
             """) =~ "feature('extra').grants must be a list of grants"
    end

    test "an entry that isn't a table" do
      assert grants_error("""
             [feature.extra]
             grants = ["rage"]
             """) =~ "feature('extra').grants[0] must be a table"
    end

    test "an entry with an unknown key" do
      assert grants_error("""
             [feature.extra]
             grants = [{type = "feature", id = "rage", at_level = 3}]
             """) =~ ~s|feature('extra').grants[0] has "at_level"|
    end

    test "an entry without type or id" do
      assert grants_error("""
             [feature.extra]
             grants = [{type = "feature"}]
             """) =~ "needs the granted concept's type and id"
    end

    test "an undefined concept" do
      assert grants_error("""
             [feature.extra]
             grants = [{type = "feature", id = "nope"}]
             """) =~ "grants feature('nope'), which isn't defined"
    end

    test "a when that doesn't parse, isn't a string, or reads no node" do
      assert grants_error("""
             [feature.extra]
             grants = [{type = "feature", id = "rage", when = "1 +"}]
             """) =~ ~s|feature('extra').grants[0].when: "1 +" doesn't parse|

      assert grants_error("""
             [feature.extra]
             grants = [{type = "feature", id = "rage", when = true}]
             """) =~ "when must be a formula string, got: true"

      assert grants_error("""
             [feature.extra]
             grants = [{type = "feature", id = "rage", when = "class('bard').level >= 1"}]
             """) =~ "reads class('bard').level, which isn't a node"
    end

    test "granting a class, an appliable concept or a reserved one" do
      for {type, id} <- [
            {"class", "fighter"},
            {"condition", "raging"},
            {"award", "experience_points"}
          ] do
        assert grants_error("""
               [feature.extra]
               grants = [{type = "#{type}", id = "#{id}"}]
               """) =~
                 ~s|grants #{type}('#{id}'), but a concept of type "#{type}" can't be granted|
      end
    end

    test "a grant declared on a reserved concept" do
      assert grants_error("""
             [award.bonus]
             value_type = "integer"
             effect_target = "character_trait('experience_points').total"
             grants = [{type = "feature", id = "rage"}]
             """) =~ ~s|award('bonus').grants: a concept of type "award" can't grant concepts|
    end
  end

  describe "cycles" do
    defp build_replacing(from, to) do
      with {:ok, data} <-
             GrantsFixture.load_modified(fn dir ->
               GrantsFixture.replace_in(dir, "concepts/classes.toml", from, to)
             end) do
        Graph.build(data)
      end
    end

    @fast_movement_when ~s|id = "fast_movement", when = "class('barbarian').level >= 3"|

    test "a when reading what the granted concept contributes to is one" do
      assert {:error, {:cycle_detected, _}} =
               build_replacing(
                 @fast_movement_when,
                 ~s|id = "fast_movement", when = "character_trait('speed').feet < 100"|
               )
    end

    test "so is one reading what the granted concept's choices could contribute to" do
      assert {:error, {:cycle_detected, _}} =
               build_replacing(
                 ~s|when = "class('fighter').level >= 2"|,
                 ~s|when = "character_trait('attack_bonus').bonus < 5"|
               )
    end

    test "so is a concept granting what grants it" do
      assert {:error, {:cycle_detected, _}} =
               build_replacing(
                 ~s|name = "Feral Instinct"|,
                 ~s|name = "Feral Instinct"\ngrants = [{type = "feature", id = "fast_movement"}]|
               )
    end

    test "a when reading what other concepts contribute to isn't" do
      # Fast Movement contributes to speed, Unarmored Defense to nothing.
      assert {:ok, _built} =
               build_replacing(
                 ~s|{type = "feature", id = "unarmored_defense"}|,
                 ~s|{type = "feature", id = "unarmored_defense", | <>
                   ~s|when = "character_trait('speed').feet >= 40"}|
               )
    end
  end
end
