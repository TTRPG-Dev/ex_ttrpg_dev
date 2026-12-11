defmodule ExTTRPGDev.RuleSystem.TimeRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, TimeRules}
  alias ExTTRPGDevTest.AppliedFixture

  doctest TimeRules

  defp build(modify) do
    {:ok, data} = AppliedFixture.load_modified(modify)
    Graph.build(data)
  end

  defp write_units(dir, toml), do: File.write!(Path.join(dir, "concepts/time.toml"), toml)

  test "the fixture's units convert to seconds" do
    {:ok, data} = Loader.load(AppliedFixture.path())
    assert {:ok, _} = Graph.build(data)

    assert TimeRules.units(data.concept_metadata) ==
             %{"second" => 1, "round" => 6, "minute" => 60, "hour" => 3600}

    assert TimeRules.base_unit(data.concept_metadata) == "second"
  end

  test "a system without time units builds" do
    assert {:ok, built} = build(&File.rm!(Path.join(&1, "concepts/time.toml")))
    assert TimeRules.units(built.concept_metadata) == %{}
    assert TimeRules.base_unit(built.concept_metadata) == nil
  end

  test "bad units fail the build" do
    for {toml, expected} <- [
          {"[time_unit.second]\n[time_unit.tick]", "2 time_units have no equals"},
          {"""
           [time_unit.a]
           equals = {amount = 2, unit = "b"}
           [time_unit.b]
           equals = {amount = 2, unit = "a"}
           """, "no time_unit is the base unit"},
          {"""
           [time_unit.second]
           [time_unit.a]
           equals = {amount = 2, unit = "b"}
           [time_unit.b]
           equals = {amount = 2, unit = "a"}
           """, "equals loops: a = b = a"},
          {"""
           [time_unit.second]
           [time_unit.round]
           equals = {amount = 0, unit = "second"}
           """, "time_unit('round').equals.amount must be a positive integer"},
          {"""
           [time_unit.second]
           [time_unit.round]
           equals = {amount = 1.5, unit = "second"}
           """, "must be a positive integer"},
          {"""
           [time_unit.second]
           [time_unit.round]
           equals = {amount = 6, unit = "tick"}
           """, ~s(names "tick", which isn't a declared time_unit)},
          {"""
           [time_unit.second]
           [time_unit.round]
           equals = 6
           """, "must be a table of amount and unit"},
          {"""
           [time_unit.second]
           contributes = [{target = "character_trait('speed').feet", value = 1}]
           """, "never an active concept"}
        ] do
      assert {:error, {:invalid_time_unit, message}} = build(&write_units(&1, toml)),
             "expected #{inspect(expected)} for:\n#{toml}"

      assert message =~ expected
    end
  end
end
