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
end
