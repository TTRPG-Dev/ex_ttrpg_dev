defmodule ExTTRPGDev.RuleSystem.FormulaRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Effect, FormulaRules, Graph, InventoryRules, Loader, Node}
  alias ExTTRPGDevTest.ResourcesFixture

  doctest FormulaRules

  @score {"stat", "might", "score"}
  @bonus {"stat", "might", "bonus"}

  defp data(nodes, effects \\ [], concept_metadata \\ %{}) do
    %{
      nodes:
        Map.merge(
          %{@score => %Node{type: :generated}, @bonus => %Node{type: :accumulator, base: "0"}},
          nodes
        ),
      rolling_methods: %{},
      effects: effects,
      concept_metadata: Map.merge(%{{"stat", "might"} => %{}}, concept_metadata)
    }
  end

  defp contribution(fields) do
    struct!(%Effect{source: {"feat", "tough"}, target: @bonus, value: 1}, fields)
  end

  describe "node formulas" do
    test "a formula node's formula must parse" do
      nodes = %{{"stat", "might", "half"} => %Node{type: :formula, formula: "floor("}}

      assert {:error, {:invalid_formula, message}} = Graph.build(data(nodes))
      assert message =~ "stat('might').half: \"floor(\" doesn't parse"
    end

    test "an accumulator's base must parse" do
      nodes = %{@bonus => %Node{type: :accumulator, base: "stat('might').score *"}}

      assert {:error, {:invalid_formula, message}} = Graph.build(data(nodes))
      assert message =~ "stat('might').bonus: "
      assert message =~ "unexpected end of formula"
    end

    test "a mapping's input must parse" do
      nodes = %{
        {"stat", "might", "tier"} => %Node{type: :mapping, input: "1 1", steps: [[0, 1]]}
      }

      assert {:error, {:invalid_formula, message}} = Graph.build(data(nodes))
      assert message =~ "stat('might').tier: \"1 1\" doesn't parse"
    end

    test "a resource's max must parse" do
      {:ok, loaded} = Loader.load(ResourcesFixture.path())
      max = {"resource", "hit_dice", "max"}
      loaded = put_in(loaded.nodes[max].formula, "character_trait('character_level').level +")

      assert {:error, {:invalid_formula, message}} = Graph.build(loaded)
      assert message =~ "resource('hit_dice').max: "
      assert message =~ "unexpected end of formula"
    end

    test "a bare variable fails the load" do
      nodes = %{{"stat", "might", "half"} => %Node{type: :formula, formula: "overflow + 1"}}

      assert {:error, {:invalid_formula, message}} = Graph.build(data(nodes))
      assert message =~ "bare identifier \"overflow\""
    end

    test "a formula that isn't a string fails the load" do
      nodes = %{@bonus => %Node{type: :accumulator, base: 10}}

      assert {:error, {:invalid_formula, message}} = Graph.build(data(nodes))
      assert message == "stat('might').bonus must be a formula string, got: 10"
    end
  end

  describe "contributions" do
    test "a value must parse, and the error names the contributing concept" do
      effects = [contribution(value: "2 +")]

      assert {:error, {:invalid_formula, message}} = Graph.build(data(%{}, effects))

      assert message ==
               "feat('tough') contributing to stat('might').bonus: value: \"2 +\" " <>
                 "doesn't parse: unexpected end of formula"
    end

    test "a when must parse" do
      effects = [contribution(when: "stat('might').score >=")]

      assert {:error, {:invalid_formula, message}} = Graph.build(data(%{}, effects))
      assert message =~ "feat('tough') contributing to stat('might').bonus: when: "
    end

    test "a bare variable in a value or when fails the load" do
      for fields <- [[value: "roll"], [when: "roll >= 10"]] do
        assert {:error, {:invalid_formula, message}} =
                 Graph.build(data(%{}, [contribution(fields)]))

        assert message =~ "bare identifier \"roll\""
      end
    end

    test "a value that's neither a number nor a string fails the load" do
      effects = [contribution(value: true)]

      assert {:error, {:invalid_formula, message}} = Graph.build(data(%{}, effects))
      assert message =~ "value must be a number or a formula string, got: true"
    end

    test "a when that isn't a string fails the load, false included" do
      for condition <- [false, true, 1] do
        effects = [contribution(when: condition)]

        assert {:error, {:invalid_formula, message}} = Graph.build(data(%{}, effects))
        assert message =~ "when must be a formula string, got: #{inspect(condition)}"
      end
    end

    test "item.<field> parses in a contribution from an inventory type's concept" do
      effects = [contribution(value: "item.bonus + 1", when: "item.equipped")]
      inventory = %InventoryRules{types: %{"feat" => %{schema: %{}}}}

      assert {:ok, _} = Graph.build(Map.put(data(%{}, effects), :inventory_rules, inventory))
    end

    test "item.<field> fails anywhere it's never substituted" do
      node = %{@bonus => %Node{type: :accumulator, base: "item.bonus"}}
      effect = [contribution(value: "item.bonus")]

      for loaded <- [data(node), data(%{}, effect)] do
        assert {:error, {:invalid_formula, message}} = Graph.build(loaded)
        assert message =~ "\"item.bonus\" doesn't parse"
      end
    end

    test "a choice's contributes_value must parse" do
      metadata = %{
        {"feat", "tough"} => %{
          "choices" => %{
            "boost" => %{
              "type" => "stat",
              "options" => ["might"],
              "contributes_field" => "bonus",
              "contributes_value" => "1 +"
            }
          }
        }
      }

      assert {:error, {:invalid_formula, message}} = Graph.build(data(%{}, [], metadata))
      assert message =~ "feat('tough').choices.boost.contributes_value: \"1 +\" doesn't parse"
    end
  end

  test "the bundled systems' formulas parse" do
    path = Application.app_dir(:ex_ttrpg_dev, "priv/system_configs")

    for system <- File.ls!(path) do
      {:ok, loaded} = Loader.load(Path.join(path, system))
      assert {:ok, _} = Graph.build(loaded)
    end
  end
end
