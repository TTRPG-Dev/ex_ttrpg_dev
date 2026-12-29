defmodule ExTTRPGDev.CLI.TablePlayTest do
  # Spending and restoring resources, events and resource actions over
  # the protocol (#359).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "table-play-human-fighter"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  defp run(command, fields),
    do: run(Map.merge(%{"command" => command, "character" => @slug}, fields))

  defp hit_points, do: Characters.load_character!(@slug).resource_usage["hit_points"]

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

  describe "characters.resources.spend" do
    test "saves the spend and reports what changed" do
      assert %{status: "ok", data: data} =
               run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 5})

      assert data.overflow == nil

      assert data.changes == %{
               resources: [
                 %{
                   id: "hit_points",
                   name: "Hit Points",
                   current_before: 12,
                   current: 7,
                   temporary_before: 0,
                   temporary: 0,
                   max_before: 12,
                   max: 12,
                   unlimited_before: false,
                   unlimited: false,
                   used_before: nil,
                   used: nil
                 }
               ],
               applied: []
             }

      assert %{used: 5} = hit_points()
    end

    test "with clamp, stops at 0, reports the overflow and what the hooks did" do
      assert %{status: "ok", data: data} =
               run("characters.resources.spend", %{
                 "resource" => "hit_points",
                 "amount" => 20,
                 "clamp" => true
               })

      assert data.overflow == 8
      assert [%{id: "hit_points", current: 0}] = data.changes.resources
      assert [%{concept_id: "unconscious", applied: true}] = data.changes.applied

      # At 0 hit points a death save is available.
      assert Enum.find(data.actions, &(&1.id == "death_save")).available
    end

    test "more than the character has is refused and saves nothing" do
      assert %{status: "error", message: message} =
               run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 20})

      assert message == "not enough hit_points: 12 left (use --clamp to spend what's there)"
      assert hit_points() == nil
    end

    test "a clamp that isn't a boolean is refused" do
      assert %{status: "error", message: ~s("clamp" must be true or false, got: "yes")} =
               run("characters.resources.spend", %{
                 "resource" => "hit_points",
                 "amount" => 1,
                 "clamp" => "yes"
               })
    end

    test "an unknown resource or a bad amount is refused with a message" do
      assert %{status: "error", message: ~s(unknown resource: "mana")} =
               run("characters.resources.spend", %{"resource" => "mana", "amount" => 1})

      assert %{status: "error", message: ~s(amount must be a whole number, 0 or more, got: "3")} =
               run("characters.resources.spend", %{"resource" => "hit_points", "amount" => "3"})
    end
  end

  describe "characters.resources.restore and .temp" do
    test "restore heals, never past the max" do
      run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 5})

      assert %{status: "ok", data: %{changes: %{resources: [%{current: 12}]}}} =
               run("characters.resources.restore", %{"resource" => "hit_points", "amount" => 50})
    end

    test "temp sets the temporary pool, and is refused for a resource without one" do
      assert %{status: "ok", data: %{changes: %{resources: [%{temporary: 5}]}}} =
               run("characters.resources.temp", %{"resource" => "hit_points", "amount" => 5})

      assert %{status: "error", message: "hit_dice_d10 has no temporary pool"} =
               run("characters.resources.temp", %{"resource" => "hit_dice_d10", "amount" => 5})
    end
  end

  describe "characters.event" do
    test "a long rest recovers resources and names the event" do
      run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 5})

      assert %{status: "ok", data: data} = run("characters.event", %{"event" => "long_rest"})

      assert data.event == %{id: "long_rest", name: "Long Rest"}
      assert [%{id: "hit_points", current_before: 7, current: 12}] = data.changes.resources
    end

    test "an event whose requirement fails is refused" do
      run("characters.resources.spend", %{
        "resource" => "hit_points",
        "amount" => 12,
        "clamp" => true
      })

      assert %{status: "error", message: message} =
               run("characters.event", %{"event" => "long_rest"})

      assert message == "the character doesn't meet the requirement to take a long_rest"
    end

    test "an unknown event is refused" do
      assert %{status: "error", message: ~s(unknown event: "nap")} =
               run("characters.event", %{"event" => "nap"})
    end
  end

  describe "characters.perform" do
    test "an exchange during its event spends, restores and reports the roll" do
      run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 10})

      assert %{status: "ok", data: data} =
               run("characters.perform", %{
                 "action" => "spend_hit_die_d10",
                 "during" => "short_rest"
               })

      assert %{kind: "exchange", rolled: rolled, restored: restored} = data.result
      assert rolled in 1..10 and restored == rolled + 2

      by_id = Map.new(data.changes.resources, &{&1.id, &1})
      assert by_id["hit_dice_d10"].current == 0
      assert by_id["hit_points"].current == min(12, 2 + restored)
    end

    test "an action limited to events is refused outside them" do
      assert %{status: "error", message: message} =
               run("characters.perform", %{"action" => "spend_hit_die_d10"})

      assert message == "spend_hit_die_d10 can only be performed during short_rest"

      assert %{status: "error", message: message} =
               run("characters.perform", %{
                 "action" => "spend_hit_die_d10",
                 "during" => "long_rest"
               })

      assert message == "spend_hit_die_d10 can only be performed during short_rest, not long_rest"
    end

    test "a rolled outcome action reports its roll, outcome and made roll" do
      run("characters.resources.spend", %{
        "resource" => "hit_points",
        "amount" => 12,
        "clamp" => true
      })

      assert %{status: "ok", data: %{result: result}} =
               run("characters.perform", %{"action" => "death_save"})

      assert %{kind: "rolled", roll: roll, outcome: outcome, roll_result: roll_result} = result
      assert roll in 1..20 and outcome in 1..4
      assert roll_result.roll_name == "Saving Throw"
    end

    test "an unavailable action is refused" do
      assert %{status: "error", message: "death_save isn't available to the character now"} =
               run("characters.perform", %{"action" => "death_save"})
    end
  end
end
