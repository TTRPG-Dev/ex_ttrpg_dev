defmodule ExTTRPGDev.RuleSystem.ExpressionTest do
  use ExUnit.Case, async: true
  alias ExTTRPGDev.RuleSystem.{Dice, Expression}

  doctest Expression

  describe "extract_refs/1" do
    test "extracts a single ref from a modifier formula" do
      refs = Expression.extract_refs("floor((attr('dexterity').total_score - 10) / 2)")
      assert refs == [{"attr", "dexterity", "total_score"}]
    end

    test "extracts a single ref from a simple reference" do
      refs = Expression.extract_refs("attr('strength').modifier")
      assert refs == [{"attr", "strength", "modifier"}]
    end

    test "extracts multiple different refs" do
      formula = "attr('strength').modifier + skill('athletics').bonus"
      refs = Expression.extract_refs(formula)
      assert {"attr", "strength", "modifier"} in refs
      assert {"skill", "athletics", "bonus"} in refs
    end

    test "deduplicates repeated refs" do
      formula = "attr('dexterity').modifier + attr('dexterity').modifier"
      refs = Expression.extract_refs(formula)
      assert refs == [{"attr", "dexterity", "modifier"}]
    end

    test "returns empty list for formula with no refs" do
      assert Expression.extract_refs("42") == []
      assert Expression.extract_refs("floor(10 / 2)") == []
    end
  end

  describe "evaluate/2" do
    test "evaluates D&D modifier formula correctly for score 18" do
      bindings = %{{"attr", "dexterity", "total_score"} => 18}

      assert {:ok, 4} =
               Expression.evaluate("floor((attr('dexterity').total_score - 10) / 2)", bindings)
    end

    test "evaluates D&D modifier formula with odd score (floors correctly)" do
      bindings = %{{"attr", "dexterity", "total_score"} => 15}

      assert {:ok, 2} =
               Expression.evaluate("floor((attr('dexterity').total_score - 10) / 2)", bindings)
    end

    test "evaluates D&D modifier formula with score below 10 (negative modifier)" do
      bindings = %{{"attr", "dexterity", "total_score"} => 8}

      assert {:ok, -1} =
               Expression.evaluate("floor((attr('dexterity').total_score - 10) / 2)", bindings)
    end

    test "evaluates a simple reference formula" do
      bindings = %{{"attr", "strength", "base_score"} => 14}
      assert {:ok, 14} = Expression.evaluate("attr('strength').base_score", bindings)
    end

    test "evaluates formula with multiple refs" do
      bindings = %{
        {"attr", "strength", "modifier"} => 2,
        {"skill", "athletics", "bonus"} => 3
      }

      assert {:ok, 5} =
               Expression.evaluate(
                 "attr('strength').modifier + skill('athletics').bonus",
                 bindings
               )
    end

    test "returns error on unresolvable formula" do
      assert {:error, _} = Expression.evaluate("attr('dexterity').total_score", %{})
    end

    test "returns error when expression raises at eval time" do
      # Formula has no refs, so substitution is a no-op, but it calls an undefined function
      assert {:error, {:eval_error, _, _}} =
               Expression.evaluate("undefined_function_xyz()", %{})
    end

    test "resolves refs sharing a prefix regardless of binding order" do
      bindings = %{
        {"attr", "strength", "mod"} => 100,
        {"attr", "strength", "modifier"} => 3
      }

      assert {:ok, 103} =
               Expression.evaluate("attr('strength').mod + attr('strength').modifier", bindings)

      assert {:ok, 103} =
               Expression.evaluate("attr('strength').modifier + attr('strength').mod", bindings)
    end

    test "supports unary minus on parenthesized expressions" do
      bindings = %{{"ability", "dexterity", "modifier"} => 4}

      assert {:ok, -2} =
               Expression.evaluate("-(max(0, ability('dexterity').modifier - 2))", bindings)
    end

    test "supports ceil and trunc" do
      assert {:ok, 3} = Expression.evaluate("ceil(5 / 2)", %{})
      assert {:ok, 2} = Expression.evaluate("trunc(5 / 2)", %{})
    end

    test "supports min and abs" do
      assert {:ok, 2} = Expression.evaluate("min(2, 5)", %{})
      assert {:ok, 3} = Expression.evaluate("abs(0 - 3)", %{})
    end

    test "division produces floats; floor converts to integer" do
      assert {:ok, 2.5} = Expression.evaluate("10 / 4", %{})
      assert {:ok, 2} = Expression.evaluate("floor(10 / 4)", %{})
    end

    test "division by zero returns an error instead of raising" do
      assert {:error, {:eval_error, message, _}} = Expression.evaluate("1 / 0", %{})
      assert message =~ "division by zero"
    end

    test "evaluates boolean literals" do
      assert {:ok, true} = Expression.evaluate("true", %{})
      assert {:ok, false} = Expression.evaluate("false", %{})
    end

    test "evaluates comparisons and boolean logic" do
      assert {:ok, false} = Expression.evaluate("1 > 2", %{})
      assert {:ok, true} = Expression.evaluate("2 >= 2 and not false", %{})
      assert {:ok, true} = Expression.evaluate("1 == 2 or 3 != 4", %{})
    end

    test "comparison against a ref value" do
      bindings = %{{"character_trait", "character_level", "level"} => 5}

      assert {:ok, true} =
               Expression.evaluate("character_trait('character_level').level >= 5", bindings)
    end

    test "rejects module calls and atoms at parse time" do
      assert {:error, {:parse_error, _, _}} =
               Expression.evaluate(~s|System.cmd("rm", ["-rf", "/"])|, %{})

      assert {:error, {:parse_error, _, _}} = Expression.evaluate(":os.cmd('id')", %{})
      assert {:error, {:parse_error, _, _}} = Expression.evaluate("IO.puts(1)", %{})
    end

    test "rejects non-whitelisted functions at eval time" do
      assert {:error, {:eval_error, message, _}} = Expression.evaluate("self()", %{})
      assert message =~ "unknown function"
    end

    test "rejects bare identifiers" do
      assert {:error, {:parse_error, _, _}} = Expression.evaluate("strength", %{})
    end

    test "rejects malformed syntax" do
      assert {:error, {:parse_error, _, _}} = Expression.evaluate("1 + ", %{})
      assert {:error, {:parse_error, _, _}} = Expression.evaluate("1 2", %{})
      assert {:error, {:parse_error, _, _}} = Expression.evaluate("(1 + 2", %{})
    end

    test "arithmetic on booleans returns an error" do
      assert {:error, {:eval_error, _, _}} = Expression.evaluate("true + 1", %{})
    end
  end

  describe "evaluate/2 with dice" do
    @level {"character_trait", "character_level", "level"}

    test "dice/2 builds a dice value from computed arguments" do
      formula = "dice(ceil(character_trait('character_level').level / 2), 6)"

      assert {:ok, %Dice{terms: [{3, 6}]}} = Expression.evaluate(formula, %{@level => 5})
    end

    test "dice/2 accepts a zero count" do
      assert {:ok, %Dice{terms: [{0, 6}]}} = Expression.evaluate("dice(0, 6)", %{})
    end

    test "dice with the wrong arity names the expected call" do
      assert {:error, {:eval_error, message, "dice(6)"}} = Expression.evaluate("dice(6)", %{})
      assert message =~ "use dice(count, sides)"
    end

    test "dice/2 rejects non-integer arguments" do
      assert {:error, {:eval_error, message, _}} = Expression.evaluate("dice(5 / 2, 6)", %{})
      assert message =~ "non-negative integer"
      assert {:error, {:eval_error, _, _}} = Expression.evaluate("dice(1, true)", %{})
    end

    test "offsets, sums and scales dice" do
      assert {:ok, %Dice{terms: [{2, 6}], modifier: 3}} =
               Expression.evaluate("dice(2, 6) + 3", %{})

      assert {:ok, %Dice{modifier: -1}} = Expression.evaluate("dice(1, 8) - 1", %{})

      assert {:ok, %Dice{terms: [{3, 6}]}} =
               Expression.evaluate("dice(1, 6) + dice(2, 6)", %{})

      assert {:ok, %Dice{terms: [{5, 4}], multiplier: 10}} =
               Expression.evaluate("dice(5, 4) * 10", %{})

      assert {:ok, %Dice{modifier: 2}} = Expression.evaluate("2 + dice(1, 6)", %{})
    end

    test "pools dice of different sizes" do
      bindings = %{{"equipment", "greatsword", "damage"} => Dice.parse!("2d6+3")}

      assert {:ok, %Dice{terms: [{2, 6}, {1, 8}], modifier: 3}} =
               Expression.evaluate("equipment('greatsword').damage + dice(1, 8)", bindings)
    end

    test "dice flow through references" do
      bindings = %{{"class", "monk", "martial_arts"} => Dice.parse!("1d6")}

      assert {:ok, %Dice{terms: [{1, 6}], modifier: 2}} =
               Expression.evaluate("class('monk').martial_arts + 2", bindings)
    end

    test "mixing incompatible values is an eval error" do
      for formula <- [
            "dice(1, 6) * 10 + dice(1, 8)",
            "dice(1, 6) / 2",
            "dice(1, 6) - dice(1, 6)",
            "10 - dice(1, 6)",
            "dice(1, 6) * dice(1, 6)",
            "dice(1, 6) * 0",
            "dice(1, 6) + 1.5",
            "dice(1, 6) + true",
            "-dice(1, 6)",
            "dice(1, 6) > 3",
            "floor(dice(1, 6))"
          ] do
        assert {:error, {:eval_error, _, ^formula}} = Expression.evaluate(formula, %{}),
               "expected #{formula} to be an eval error"
      end
    end
  end

  describe "if/3" do
    @body {"character_trait", "armor_worn", "body"}
    @con {"ability", "constitution", "modifier"}
    @formula "if(character_trait('armor_worn').body == 0, ability('constitution').modifier, 0)"

    test "is the first branch when the condition is true, the second when false" do
      assert {:ok, 3} = Expression.evaluate(@formula, %{@body => 0, @con => 3})
      assert {:ok, 0} = Expression.evaluate(@formula, %{@body => 1, @con => 3})
    end

    test "references in every argument are dependencies" do
      assert Enum.sort(Expression.extract_refs(@formula)) == Enum.sort([@body, @con])

      assert {:error, {:missing_binding, "ability('constitution').modifier"}} =
               Expression.evaluate(@formula, %{@body => 1})
    end

    test "evaluates only the branch taken" do
      assert {:ok, 0} = Expression.evaluate("if(true, 0, 1 / 0)", %{})
      assert {:ok, 1} = Expression.evaluate("if(false, 1 / 0, 1)", %{})
    end

    test "a condition that isn't a boolean is an eval error" do
      assert {:error, {:eval_error, message, _}} = Expression.evaluate("if(1, 2, 3)", %{})
      assert message =~ ~s|"if" requires a boolean, got: 1|
    end

    test "nests, and branches may be dice" do
      assert {:ok, %Dice{}} = Expression.evaluate("if(true, dice(1, 6), 0)", %{})
      assert {:ok, 2} = Expression.evaluate("if(false, 1, if(true, 2, 3))", %{})
    end

    test "any other arity is an eval error" do
      for formula <- ["if(true, 1)", "if(true, 1, 2, 3)", "if()"] do
        assert {:error, {:eval_error, message, ^formula}} = Expression.evaluate(formula, %{})
        assert message =~ "use if(condition, then, else)"
      end
    end
  end

  describe "parse/1" do
    test "parses a valid formula" do
      assert {:ok, _ast} = Expression.parse("floor((attr('dexterity').total_score - 10) / 2)")
    end

    test "returns a parse error for invalid syntax" do
      assert {:error, {:parse_error, _}} = Expression.parse("1 +")
    end

    test "allows the variables given to stand bare, and only those" do
      assert {:ok, _ast} = Expression.parse("overflow >= 10", ["overflow"])
      assert {:error, {:parse_error, _}} = Expression.parse("overflow >= 10")
      assert {:error, {:parse_error, _}} = Expression.parse("roll >= 10", ["overflow"])
    end
  end

  describe "evaluate/3" do
    test "reads variables alongside node references" do
      bindings = %{{"resource", "hit_points", "max"} => 67}

      assert Expression.evaluate(
               "overflow >= resource('hit_points').max",
               bindings,
               %{"overflow" => 73}
             ) == {:ok, true}
    end

    test "a variable's name is still a function name before a parenthesis" do
      assert Expression.evaluate("max(max, 3)", %{}, %{"max" => 5}) == {:ok, 5}
    end

    test "a name inside a reference isn't a variable" do
      bindings = %{{"roll", "roll", "roll"} => 4}

      assert Expression.evaluate("roll('roll').roll + roll", bindings, %{"roll" => 1}) ==
               {:ok, 5}
    end
  end

  describe "bind_concept/3" do
    test "makes every reference through the variable name the concept" do
      formula = "skill(option).proficiency >= 1 and skill(option).expertise == 0"

      assert Expression.bind_concept(formula, "option", "stealth") ==
               "skill('stealth').proficiency >= 1 and skill('stealth').expertise == 0"
    end

    test "leaves other references and similar names alone" do
      formula = "ability('dexterity').modifier + skill(options).modifier"
      assert Expression.bind_concept(formula, "option", "stealth") == formula
    end

    test "a bound formula evaluates against the concept's node" do
      bound = Expression.bind_concept("skill(option).proficiency == 0", "option", "stealth")

      assert Expression.evaluate(bound, %{{"skill", "stealth", "proficiency"} => 1}) ==
               {:ok, false}
    end

    test "the variable outside a reference is left for parsing to reject" do
      bound = Expression.bind_concept("option == 1", "option", "stealth")
      assert {:error, {:parse_error, _}} = Expression.parse(bound)
    end
  end

  describe "unrounded_division?/1" do
    for {formula, expected} <- [
          {"a('x').y / 2", true},
          {"max(1, a('x').y / 2)", true},
          {"-(a('x').y / 2)", true},
          {"a('x').y / 2 > 1", true},
          {"floor(a('x').y / 2)", false},
          {"max(1, ceil(a('x').y / 2))", false},
          {"trunc(a('x').y / 3) + 1", false},
          {"a('x').y * 2", false},
          {"dice(1, 10) + 2", false},
          {"max(1,", false}
        ] do
      @formula formula
      @expected expected

      test "#{inspect(formula)} is #{expected}" do
        assert Expression.unrounded_division?(@formula) == @expected
      end
    end
  end
end
