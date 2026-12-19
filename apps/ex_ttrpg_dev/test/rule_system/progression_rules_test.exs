defmodule ExTTRPGDev.RuleSystem.ProgressionRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.ProgressionRules

  doctest ProgressionRules

  defp progression(filter),
    do: %{{"character_progression", "wizard_spells"} => %{"type" => "spell", "filter" => filter}}

  describe "filter.field_includes" do
    test "a string field and value is valid" do
      assert :ok =
               ProgressionRules.validate(
                 progression(%{"field_includes" => %{"field" => "classes", "value" => "wizard"}})
               )
    end

    test "a progression without it is valid" do
      assert :ok = ProgressionRules.validate(progression(%{"level" => 0}))
    end

    for {label, value} <- [
          {"a string", "wizard"},
          {"a missing value", %{"field" => "classes"}},
          {"a non-string value", %{"field" => "classes", "value" => 1}},
          {"an extra key", %{"field" => "classes", "value" => "wizard", "type" => "class"}}
        ] do
      test "#{label} fails the load" do
        assert {:error, {:invalid_progression, message}} =
                 ProgressionRules.validate(
                   progression(%{"field_includes" => unquote(Macro.escape(value))})
                 )

        assert message =~
                 "character_progression.wizard_spells.filter.field_includes must be a table " <>
                   "of a string field and a string value"
      end
    end
  end

  for bad <- ["wizard", ["level"], 0] do
    test "a filter of #{inspect(bad)} fails the load instead of crashing it" do
      assert {:error, {:invalid_progression, message}} =
               ProgressionRules.validate(progression(unquote(bad)))

      assert message ==
               "character_progression.wizard_spells.filter must be a table, got: " <>
                 inspect(unquote(bad))
    end
  end

  describe "source" do
    defp with_source(source) do
      %{
        {"character_progression", "wizard_spells"} => %{"type" => "spell", "source" => source},
        {"class", "wizard"} => %{"name" => "Wizard"}
      }
    end

    test "a type_id.concept_id naming a defined concept is valid" do
      assert :ok = ProgressionRules.validate(with_source("class.wizard"))
    end

    test "naming an undefined concept fails the load" do
      assert {:error, {:invalid_progression, message}} =
               ProgressionRules.validate(with_source("class.artificer"))

      assert message ==
               "character_progression.wizard_spells.source names class('artificer'), " <>
                 "which isn't defined"
    end

    for bad <- ["wizard", "class.", ".wizard", 5] do
      test "#{inspect(bad)} fails the load" do
        assert {:error, {:invalid_progression, message}} =
                 ProgressionRules.validate(with_source(unquote(bad)))

        assert message =~
                 ~s|character_progression.wizard_spells.source must be a "type_id.concept_id" string|
      end
    end
  end
end
