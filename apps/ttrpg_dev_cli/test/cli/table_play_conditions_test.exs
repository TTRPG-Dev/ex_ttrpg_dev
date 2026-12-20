defmodule ExTTRPGDev.CLI.TablePlayConditionsTest do
  # Applying and removing concepts, and passing time, over the protocol
  # (#359).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "table-play-conditions-fighter"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  defp run(command, fields),
    do: run(Map.merge(%{"command" => command, "character" => @slug}, fields))

  # A first-level human fighter with every ability at 14: 12 hit points
  # and one d10 Hit Die.
  setup do
    system = RuleSystems.load_system!("dnd_5e_srd")

    decisions = [
      %Decision{scope: nil, choice: "class", selection: "fighter"},
      %Decision{scope: nil, choice: "race", selection: "human"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    character = %{
      character
      | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14}),
        metadata: %{character.metadata | slug: @slug}
    }

    Characters.save_character!(character, true)
    on_exit(fn -> Characters.delete_character(@slug) end)
    :ok
  end

  defp apply(fields),
    do: run("characters.apply", Map.merge(%{"concept_type" => "condition"}, fields))

  defp applied, do: Characters.load_character!(@slug).applied_concepts

  describe "characters.apply" do
    test "applies a condition, saves it and reports it" do
      assert %{status: "ok", data: data} = apply(%{"concept_id" => "poisoned"})

      assert [
               %{
                 concept_id: "poisoned",
                 name: "Poisoned",
                 applied_before: false,
                 applied: true,
                 level: nil,
                 durations: [%{ends_on: [], time_left: nil}]
               }
             ] = data.changes.applied

      assert [%{id: "poisoned"}] = applied()
    end

    test "levels and durations are passed to the library" do
      assert %{status: "ok", data: %{changes: %{applied: [%{level: 2}]}}} =
               apply(%{"concept_id" => "exhaustion", "add_levels" => 2})

      assert %{status: "ok", data: %{changes: %{applied: [poisoned]}}} =
               apply(%{
                 "concept_id" => "poisoned",
                 "lasts" => %{"amount" => 1, "unit" => "hour"},
                 "ends_on" => [%{"event" => "turn_end", "after" => 10}]
               })

      assert poisoned.durations == [
               %{
                 ends_on: [%{event: "turn_end", name: "End of Turn", remaining: 10}],
                 time_left: %{amount: 1, unit: "hour", unit_name: "Hour"}
               }
             ]
    end

    test "an option sent as null counts as not given" do
      assert %{status: "ok", data: %{changes: %{applied: [blessed]}}} =
               apply(%{
                 "concept_id" => "blessed",
                 "lasts" => nil,
                 "ends_on" => nil,
                 "level" => nil
               })

      # Blessed's own duration: 1 minute.
      assert blessed.durations == [
               %{ends_on: [], time_left: %{amount: 1, unit: "minute", unit_name: "Minute"}}
             ]
    end

    test "a duration too long for the CLI to read back is refused" do
      # 9223372036854775807 hours is far more seconds than fit in 64 bits.
      assert %{status: "error", message: message} =
               apply(%{
                 "concept_id" => "poisoned",
                 "lasts" => %{"amount" => 9_223_372_036_854_775_807, "unit" => "hour"}
               })

      assert message =~ "too long to keep"

      assert %{status: "error", message: message} =
               apply(%{
                 "concept_id" => "poisoned",
                 "ends_on" => [%{"event" => "turn_end", "after" => 9_223_372_036_854_775_808}]
               })

      assert message =~ "too long to keep"
      assert applied() == []

      # The largest that fits is fine.
      assert %{status: "ok"} =
               apply(%{
                 "concept_id" => "poisoned",
                 "lasts" => %{"amount" => 9_223_372_036_854_775_807, "unit" => "second"}
               })
    end

    test "refusals are readable and save nothing" do
      cases = [
        {%{"concept_id" => "exhaustion"},
         "condition('exhaustion') has levels: give --level or --add-levels"},
        {%{"concept_id" => "poisoned", "level" => 2},
         "condition('poisoned') has no levels, so it takes neither --level nor --add-levels"},
        {%{"concept_id" => "exhaustion", "level" => 9},
         "condition('exhaustion')'s level must be a whole number from 1 to 6, got: 9"},
        {%{"concept_id" => "poisoned", "lasts" => %{"amount" => 1, "unit" => "week"}},
         ~s|condition('poisoned') can't last in "week": the system has no such time unit|},
        {%{"concept_id" => "poisoned", "ends_on" => ["dawn"]},
         ~s|condition('poisoned') can't end on "dawn": the system has no such event|},
        {%{"concept_id" => "poisoned", "lasts" => %{"amount" => 0, "unit" => "hour"}},
         "condition('poisoned') must last a whole number of at least 1, got: 0"},
        {%{"concept_id" => "poisoned", "lasts" => %{"amount" => 1, "unit" => "hour", "x" => 1}},
         ~s|condition('poisoned')'s lasts must be an amount and a unit, got: {"amount":1,"unit":"hour","x":1}|},
        {%{"concept_id" => "poisoned", "lasts" => "1 hour"},
         ~s|condition('poisoned')'s lasts must be an amount and a unit, got: "1 hour"|},
        {%{"concept_id" => "poisoned", "ends_on" => [%{"event" => "turn_end", "after" => 0}]},
         "condition('poisoned') can only end on an event, or after a whole number of at least 1 of one, " <>
           ~s|got: {"after":0,"event":"turn_end"}|},
        {%{
           "concept_id" => "poisoned",
           "ends_on" => %{"event" => "turn_end", "after" => 99_999_999_999_999_999_999}
         },
         "condition('poisoned')'s ends_on must be a list of events, got: " <>
           ~s|{"after":99999999999999999999,"event":"turn_end"}|},
        {%{"concept_id" => "poisoned", "ends_on" => "turn_end"},
         ~s|condition('poisoned')'s ends_on must be a list of events, got: "turn_end"|},
        {%{"concept_type" => "class", "concept_id" => "wizard"},
         "class concepts can't be applied to a character in this system"}
      ]

      for {fields, message} <- cases do
        assert %{status: "error", message: ^message} = apply(fields)
      end

      assert applied() == []
    end
  end

  describe "characters.remove" do
    test "removes an applied condition and reports it ended" do
      apply(%{"concept_id" => "poisoned"})

      assert %{status: "ok", data: %{changes: %{applied: [change]}}} =
               run("characters.remove", %{
                 "concept_type" => "condition",
                 "concept_id" => "poisoned"
               })

      assert %{applied_before: true, applied: false, durations: []} = change
      assert applied() == []
    end

    test "a concept named by anything but strings is refused as invalid arguments" do
      for command <- ["characters.apply", "characters.remove"],
          fields <- [
            %{"concept_type" => %{"a" => 1}, "concept_id" => "poisoned"},
            %{"concept_type" => "condition", "concept_id" => 7}
          ] do
        assert run(command, fields) == %{
                 status: "error",
                 message: "invalid arguments for command: #{inspect(command)}"
               }
      end
    end

    test "removing one that isn't applied changes nothing" do
      assert %{status: "ok", data: %{changes: %{applied: [], resources: []}}} =
               run("characters.remove", %{
                 "concept_type" => "condition",
                 "concept_id" => "poisoned"
               })
    end
  end

  describe "characters.pass_time" do
    test "counts durations down and ends what runs out" do
      apply(%{"concept_id" => "poisoned", "lasts" => %{"amount" => 1, "unit" => "minute"}})

      assert %{status: "ok", data: %{changes: %{applied: [%{durations: [%{time_left: left}]}]}}} =
               run("characters.pass_time", %{"amount" => 4, "unit" => "round"})

      assert left == %{amount: 6, unit: "round", unit_name: "Round"}

      assert %{status: "ok", data: %{changes: %{applied: [%{applied: false}]}}} =
               run("characters.pass_time", %{"amount" => 1, "unit" => "minute"})

      assert applied() == []
    end

    test "an unknown unit is refused" do
      assert %{status: "error", message: ~s(unknown time unit: "week")} =
               run("characters.pass_time", %{"amount" => 1, "unit" => "week"})
    end
  end
end
