defmodule ExTTRPGDev.RuleSystem.TimeRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, TimeRules}
  alias ExTTRPGDevTest.AppliedFixture

  doctest TimeRules

  defp build(modify) do
    {:ok, data} = AppliedFixture.load_modified(modify)
    Graph.build(data)
  end

  # The timed conditions read the fixture's units, so they go too.
  defp write_units(dir, toml) do
    remove_timed_conditions(dir)
    File.write!(Path.join(dir, "concepts/time.toml"), toml)
  end

  defp remove_units(dir) do
    remove_timed_conditions(dir)
    File.rm!(Path.join(dir, "concepts/time.toml"))
  end

  defp remove_timed_conditions(dir),
    do: File.rm!(Path.join(dir, "concepts/timed_conditions.toml"))

  test "the fixture's units convert to seconds" do
    {:ok, data} = Loader.load(AppliedFixture.path())
    assert {:ok, _} = Graph.build(data)

    assert TimeRules.units(data.concept_metadata) ==
             %{"second" => 1, "round" => 6, "minute" => 60, "hour" => 3600}

    assert TimeRules.base_unit(data.concept_metadata) == "second"
  end

  test "dnd_5e_srd declares second, round, minute, hour and day" do
    {:ok, data} =
      Loader.load(Application.app_dir(:ex_ttrpg_dev, "priv/system_configs/dnd_5e_srd"))

    assert {:ok, _} = Graph.build(data)

    assert TimeRules.units(data.concept_metadata) ==
             %{"second" => 1, "round" => 6, "minute" => 60, "hour" => 3600, "day" => 86_400}
  end

  test "a system without time units builds" do
    assert {:ok, built} = build(&remove_units/1)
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

  describe "lasts and takes" do
    defp with_conditions(dir, toml), do: AppliedFixture.append_conditions(dir, toml)

    defp with_rest_taking(dir, takes) do
      AppliedFixture.replace_in(
        dir,
        "concepts/resources.toml",
        ~s(name = "Long Rest"),
        ~s(name = "Long Rest"\ntakes = #{takes})
      )
    end

    test "load when they name declared units" do
      assert {:ok, _} =
               build(fn dir ->
                 with_conditions(dir, """
                 [condition.shielded]
                 lasts = {amount = 8, unit = "hour"}
                 ends_on = ["long_rest"]
                 """)

                 with_rest_taking(dir, ~s({amount = 8, unit = "hour"}))
               end)
    end

    test "a bad lasts fails the build" do
      for {lasts, expected} <- [
            {~s({amount = 1, unit = "day"}), ~s("day", which isn't a declared time_unit)},
            {~s({amount = 0, unit = "minute"}), "positive integer amount"},
            {~s({amount = 1}), "positive integer amount"},
            {~s("1 minute"), "positive integer amount"}
          ] do
        assert {:error, {:invalid_lasts, message}} =
                 build(&with_conditions(&1, "[condition.doomed]\nlasts = #{lasts}"))

        assert message =~ "condition('doomed').lasts"
        assert message =~ expected
      end
    end

    test "a broken unit is reported as itself, not as an undeclared one" do
      assert {:error, {:invalid_time_unit, message}} =
               build(fn dir ->
                 AppliedFixture.replace_in(
                   dir,
                   "concepts/time.toml",
                   ~s|equals = {amount = 60, unit = "minute"}|,
                   ~s|equals = {amount = 1.5, unit = "minute"}|
                 )
               end)

      assert message =~ "time_unit('hour').equals.amount must be a positive integer"
    end

    test "a bad takes fails the build" do
      assert {:error, {:invalid_event, message}} =
               build(&with_rest_taking(&1, ~s({amount = 8, unit = "day"})))

      assert message =~ ~s{event('long_rest').takes names "day"}
    end

    test "are refused in a system without time units" do
      no_units = &remove_units/1

      assert {:error, {:invalid_lasts, message}} =
               build(fn dir ->
                 no_units.(dir)

                 with_conditions(
                   dir,
                   ~s([condition.doomed]\nlasts = {amount = 1, unit = "minute"})
                 )
               end)

      assert message =~ "the system declares no time_unit"

      assert {:error, {:invalid_event, message}} =
               build(fn dir ->
                 no_units.(dir)
                 with_rest_taking(dir, ~s({amount = 8, unit = "hour"}))
               end)

      assert message =~ "the system declares no time_unit"
    end
  end
end
