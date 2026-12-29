defmodule ExTTRPGDevTest.Characters.Resources do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDevTest.ResourcesFixture, as: Fixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  defp usage(used, temporary \\ 0), do: %{used: used, temporary: temporary}

  describe "resources/2" do
    test "an unused character has every resource at its max", %{system: system} do
      assert resources!(system, Fixture.character(level: 4)) == %{
               "hit_points" => %{current: 20, max: 20, temporary: 0},
               "hit_dice" => %{current: 4, max: 4},
               "second_wind" => %{current: 1, max: 1}
             }
    end

    test "current is max minus the stored usage", %{system: system} do
      character =
        Fixture.character(
          level: 4,
          resource_usage: %{"hit_points" => usage(7, 3), "hit_dice" => usage(1)}
        )

      resources = resources!(system, character)

      assert resources["hit_points"] == %{current: 13, max: 20, temporary: 3}
      assert resources["hit_dice"] == %{current: 3, max: 4}
    end

    test "a max that drops below the usage clamps current at zero", %{system: system} do
      # 3 Hit Dice used at level 4, then the character drops to level 2.
      character = Fixture.character(level: 2, resource_usage: %{"hit_dice" => usage(3)})

      assert resources!(system, character)["hit_dice"] == %{current: 0, max: 2}
    end

    test "usage of a resource the system doesn't declare is ignored", %{system: system} do
      character = Fixture.character(resource_usage: %{"mana" => usage(3)})

      assert resources!(system, character)["hit_points"].current == 20
      refute Map.has_key?(resources!(system, character), "mana")
    end
  end

  describe "a max that isn't a non-negative integer" do
    for {label, max} <- [{"dice", "dice(1, 8)"}, {"a fraction", "1 / 2"}, {"a boolean", "1 > 0"}] do
      @max max

      test "#{label} reads current 0 without failing the character" do
        system = modified_system("max = 1\n", "max = \"#{@max}\"\n")
        character = Fixture.character()

        assert %{current: 0} = resources!(system, character)["second_wind"]
        assert resources!(system, character)["hit_points"].current == 20

        assert {:error, {:invalid_resource_max, "second_wind", _}} =
                 Characters.spend(system, character, "second_wind", 1)
      end
    end
  end

  describe "formulas" do
    test "can read a resource's current and max", %{system: system} do
      character = Fixture.character(level: 3, resource_usage: %{"hit_dice" => usage(1)})
      {_effects, resolved} = Characters.resolved_state!(system, character)

      assert resolved[{"resource", "hit_dice", "current"}] == 2
      assert resolved[{"resource", "hit_dice", "max"}] == 3
    end
  end

  describe "active_effects/2" do
    test "carries the stored usage to the used and temporary nodes", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(4, 2)})
      effects = Characters.active_effects(system, character)

      assert %Effect{source: nil, target: {"resource", "hit_points", "used"}, value: 4} in effects

      assert %Effect{source: nil, target: {"resource", "hit_points", "temporary"}, value: 2} in effects
    end

    test "has no usage effects for unused resources", %{system: system} do
      effects = Characters.active_effects(system, Fixture.character())

      refute Enum.any?(effects, &match?(%Effect{target: {"resource", _, _}}, &1))
    end
  end

  describe "spend/4" do
    test "uses up the resource", %{system: system} do
      {:ok, character} = Characters.spend(system, Fixture.character(), "hit_points", 12)

      assert character.resource_usage == %{"hit_points" => usage(12)}
      assert resources!(system, character)["hit_points"].current == 8
    end

    test "spends the temporary pool before the resource", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(0, 5)})

      {:ok, character} = Characters.spend(system, character, "hit_points", 3)
      assert character.resource_usage["hit_points"] == usage(0, 2)

      {:ok, character} = Characters.spend(system, character, "hit_points", 6)
      assert character.resource_usage["hit_points"] == usage(4, 0)
    end

    test "spending past the current value is an error and changes nothing", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(15, 2)})

      assert Characters.spend(system, character, "hit_points", 8) ==
               {:error, {:insufficient_resource, "hit_points", 7}}

      assert {:ok, _} = Characters.spend(system, character, "hit_points", 7)
    end

    test "usage stored above a lowered max counts as the max", %{system: system} do
      # 3 Hit Dice used at level 4, then the character drops to level 2.
      character = Fixture.character(level: 2, resource_usage: %{"hit_dice" => usage(3)})

      assert Characters.spend(system, character, "hit_dice", 1) ==
               {:error, {:insufficient_resource, "hit_dice", 0}}
    end

    test "rejects unknown resources and invalid amounts", %{system: system} do
      character = Fixture.character()

      assert Characters.spend(system, character, "mana", 1) ==
               {:error, {:unknown_resource, "mana"}}

      for amount <- [-1, 1.5, "1"] do
        assert Characters.spend(system, character, "hit_points", amount) ==
                 {:error, {:invalid_amount, amount}}
      end
    end
  end

  describe "spend/5 with overflow: :clamp" do
    test "stops at 0, temporary pool first, and reports what's left over", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(15, 2)})

      assert {:ok, character, %{overflow: 3}} =
               Characters.spend(system, character, "hit_points", 10, overflow: :clamp)

      assert character.resource_usage["hit_points"] == usage(20, 0)
      assert resources!(system, character)["hit_points"].current == 0
    end

    test "an affordable spend overflows by 0", %{system: system} do
      assert {:ok, character, %{overflow: 0}} =
               Characters.spend(system, Fixture.character(), "hit_points", 20, overflow: :clamp)

      assert character.resource_usage["hit_points"] == usage(20)
    end

    test "spending at 0 overflows by the whole amount", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(20)})

      assert {:ok, ^character, %{overflow: 5}} =
               Characters.spend(system, character, "hit_points", 5, overflow: :clamp)
    end

    test "rejects any other overflow option", %{system: system} do
      assert Characters.spend(system, Fixture.character(), "hit_points", 1, overflow: :wrap) ==
               {:error, {:invalid_option, :overflow, :wrap}}
    end
  end

  describe "restore/4" do
    test "restores used amounts", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(10)})

      {:ok, character} = Characters.restore(system, character, "hit_points", 8)

      assert resources!(system, character)["hit_points"].current == 18
    end

    test "never exceeds the max", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(3, 4)})

      {:ok, character} = Characters.restore(system, character, "hit_points", 50)

      assert resources!(system, character)["hit_points"] ==
               %{current: 20, max: 20, temporary: 4}
    end

    test "after a lowered max, restores from the max rather than the stored usage",
         %{system: system} do
      character = Fixture.character(level: 2, resource_usage: %{"hit_dice" => usage(3)})

      {:ok, character} = Characters.restore(system, character, "hit_dice", 1)

      assert resources!(system, character)["hit_dice"] == %{current: 1, max: 2}
    end

    test "a fully restored resource leaves no usage entry", %{system: system} do
      character = Fixture.character(resource_usage: %{"second_wind" => usage(1)})

      {:ok, character} = Characters.restore(system, character, "second_wind", 1)

      assert character.resource_usage == %{}
    end

    test "rejects unknown resources and invalid amounts", %{system: system} do
      character = Fixture.character()

      assert Characters.restore(system, character, "mana", 1) ==
               {:error, {:unknown_resource, "mana"}}

      assert Characters.restore(system, character, "hit_points", -2) ==
               {:error, {:invalid_amount, -2}}
    end
  end

  describe "set_temporary/4" do
    test "replaces the temporary pool rather than stacking", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(2, 5)})

      {:ok, character} = Characters.set_temporary(system, character, "hit_points", 3)

      assert character.resource_usage["hit_points"] == usage(2, 3)
    end

    test "is only allowed on resources with a temporary pool", %{system: system} do
      assert Characters.set_temporary(system, Fixture.character(), "hit_dice", 3) ==
               {:error, {:no_temporary_pool, "hit_dice"}}
    end
  end

  describe "a usage entry loaded with unknown fields" do
    setup do
      json =
        %{
          "name" => "Misu",
          "applied_concepts" => [],
          "linked_characters" => %{},
          "metadata" => %{
            "slug" => "misu",
            "rule_system" => "sys",
            "rule_system_version" => "1.0.0"
          },
          "resource_usage" => %{"hit_points" => %{"used" => 4, "future_key" => 1}}
        }
        |> Jason.encode!()

      %{resource_usage: usage} = Character.from_json!(json)
      {:ok, character: Fixture.character(resource_usage: usage)}
    end

    test "keeps them through spending and restoring", %{system: system, character: character} do
      {:ok, character} = Characters.spend(system, character, "hit_points", 2)
      {:ok, character} = Characters.restore(system, character, "hit_points", 1)

      assert character.resource_usage["hit_points"] ==
               Map.put(usage(5), :unknown_fields, %{"future_key" => 1})
    end

    test "is kept, for them, when fully recovered", %{system: system, character: character} do
      {:ok, character} = Characters.trigger_event(system, character, "long_rest")

      assert %{"hit_points" => %{"used" => 0, "temporary" => 0, "future_key" => 1}} =
               Character.to_json_map(character)["resource_usage"]
    end
  end

  describe "trigger_event/3" do
    test "fully recovers resources that recover on the event", %{system: system} do
      character =
        Fixture.character(resource_usage: %{"hit_points" => usage(12), "second_wind" => usage(1)})

      {:ok, character} = Characters.trigger_event(system, character, "long_rest")

      assert character.resource_usage == %{}
    end

    test "leaves resources that don't recover on the event", %{system: system} do
      character =
        Fixture.character(resource_usage: %{"hit_points" => usage(12), "second_wind" => usage(1)})

      {:ok, character} = Characters.trigger_event(system, character, "short_rest")

      assert character.resource_usage == %{"hit_points" => usage(12)}
    end

    test "recovers a partial amount from the formula", %{system: system} do
      # Half the max of 5 Hit Dice, rounded down: 2.
      character = Fixture.character(level: 5, resource_usage: %{"hit_dice" => usage(5)})

      {:ok, character} = Characters.trigger_event(system, character, "long_rest")
      assert resources!(system, character)["hit_dice"] == %{current: 2, max: 5}

      # At level 1 the formula's minimum of 1 applies.
      character = Fixture.character(level: 1, resource_usage: %{"hit_dice" => usage(1)})

      {:ok, character} = Characters.trigger_event(system, character, "long_rest")
      assert resources!(system, character)["hit_dice"].current == 1
    end

    test "a partial recovery never exceeds the max", %{system: system} do
      character = Fixture.character(level: 6, resource_usage: %{"hit_dice" => usage(1)})

      {:ok, character} = Characters.trigger_event(system, character, "long_rest")

      assert resources!(system, character)["hit_dice"] == %{current: 6, max: 6}
    end

    test "clears temporary pools that expire on the event", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(0, 5)})

      {:ok, rested} = Characters.trigger_event(system, character, "short_rest")
      assert rested.resource_usage["hit_points"] == usage(0, 5)

      {:ok, rested} = Characters.trigger_event(system, character, "long_rest")
      assert rested.resource_usage == %{}
    end

    test "empties resources that deplete on the event" do
      system =
        modified_system(
          "recovers_on = [\"short_rest\", \"long_rest\"]\n",
          "depletes_on = [\"short_rest\"]\n"
        )

      {:ok, rested} = Characters.trigger_event(system, Fixture.character(), "short_rest")
      assert resources!(system, rested)["second_wind"] == %{current: 0, max: 1}

      {:ok, rested} = Characters.trigger_event(system, Fixture.character(), "long_rest")
      assert rested.resource_usage == %{}
    end

    test "emptying leaves the temporary pool alone" do
      system =
        modified_system(
          "temporary = true\n",
          "temporary = true\ndepletes_on = [\"short_rest\"]\n"
        )

      character = Fixture.character(resource_usage: %{"hit_points" => usage(3, 5)})

      {:ok, rested} = Characters.trigger_event(system, character, "short_rest")
      assert rested.resource_usage["hit_points"] == usage(20, 5)
    end

    # A budget one event grants: what was left from before is gone, and
    # the event's own recovery is all there is.
    test "emptying runs before recovering, so one event can do both" do
      system =
        modified_system(
          "recovers_on = [{event = \"long_rest\", amount",
          "depletes_on = [\"long_rest\"]\nrecovers_on = [{event = \"long_rest\", amount"
        )

      # 1 of 5 Hit Dice used; half the max, rounded down, is 2.
      character = Fixture.character(level: 5, resource_usage: %{"hit_dice" => usage(1)})

      {:ok, rested} = Characters.trigger_event(system, character, "long_rest")
      assert resources!(system, rested)["hit_dice"] == %{current: 2, max: 5}
    end

    test "a max that isn't a non-negative integer fails the event and changes nothing" do
      system =
        modified_system(
          "max = 1\nrecovers_on = [\"short_rest\", \"long_rest\"]\n",
          "max = \"1 > 0\"\ndepletes_on = [\"short_rest\"]\n"
        )

      assert Characters.trigger_event(system, Fixture.character(), "short_rest") ==
               {:error, {:invalid_resource_max, "second_wind", true}}
    end

    test "a failed requirement is an error and changes nothing", %{system: system} do
      character =
        Fixture.character(resource_usage: %{"hit_points" => usage(20), "second_wind" => usage(1)})

      assert Characters.trigger_event(system, character, "long_rest") ==
               {:error, {:event_requirement_failed, "long_rest"}}
    end

    test "an unknown event is an error", %{system: system} do
      assert Characters.trigger_event(system, Fixture.character(), "nap") ==
               {:error, {:unknown_event, "nap"}}
    end

    test "a requirement that isn't a condition is an error" do
      system = modified_system("\"resource('hit_points').current >= 1\"", "\"dice(1, 6)\"")

      assert {:error, {:invalid_event_requirement, "long_rest", {:not_a_condition, _}}} =
               Characters.trigger_event(system, Fixture.character(), "long_rest")
    end

    test "a rolled recovery amount is never below zero" do
      # 1d4 - 10 always rolls below zero.
      system =
        modified_system(
          "\"max(1, floor(resource('hit_dice').max / 2))\"",
          "\"dice(1, 4) - 10\""
        )

      character = Fixture.character(level: 3, resource_usage: %{"hit_dice" => usage(2)})

      {:ok, character} = Characters.trigger_event(system, character, "long_rest")
      assert character.resource_usage["hit_dice"] == usage(2)
    end

    test "a recovery amount that isn't an integer or dice is an error" do
      system =
        modified_system("\"max(1, floor(resource('hit_dice').max / 2))\"", "\"1.5\"")

      character = Fixture.character(resource_usage: %{"hit_dice" => usage(1)})

      assert Characters.trigger_event(system, character, "long_rest") ==
               {:error,
                {:invalid_recovery_amount, "hit_dice", "long_rest", {:not_an_amount, 1.5}}}
    end
  end

  describe "perform/4" do
    test "spends one resource and restores another by a roll", %{system: system} do
      # Constitution 14 is a +2 modifier.
      character =
        Fixture.character(
          level: 3,
          constitution: 14,
          resource_usage: %{"hit_points" => usage(15)}
        )

      {:ok, character, %{rolled: rolled, restored: restored}} =
        Characters.perform(system, character, "spend_hit_die", during: "short_rest")

      assert rolled in 1..10
      assert restored == rolled + 2
      assert character.resource_usage["hit_dice"] == usage(1)
      assert resources!(system, character)["hit_points"].current == 5 + restored
    end

    test "each call is one exchange, so a caller can loop", %{system: system} do
      character = Fixture.character(level: 2, resource_usage: %{"hit_points" => usage(19)})

      {:ok, character, _} =
        Characters.perform(system, character, "spend_hit_die", during: "short_rest")

      {:ok, character, _} =
        Characters.perform(system, character, "spend_hit_die", during: "short_rest")

      assert Characters.perform(system, character, "spend_hit_die", during: "short_rest") ==
               {:error, {:insufficient_resource, "hit_dice", 0}}
    end

    test "restoring never exceeds the max", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(1)})

      {:ok, character, %{restored: restored}} =
        Characters.perform(system, character, "second_wind")

      assert restored >= 2
      assert resources!(system, character)["hit_points"].current == 20
    end

    test "a roll below zero restores nothing", %{system: system} do
      # Constitution 1 is a -5 modifier, so 1d10 - 5 is below zero on a 1-4.
      character = Fixture.character(constitution: 1, resource_usage: %{"hit_points" => usage(10)})

      results =
        for _ <- 1..50 do
          character = %{character | resource_usage: %{"hit_points" => usage(10)}}

          {:ok, after_action, result} =
            Characters.perform(system, character, "spend_hit_die", during: "short_rest")

          {after_action, result}
        end

      for {after_action, %{rolled: rolled, restored: restored}} <- results do
        assert restored == max(rolled - 5, 0)
        assert resources!(system, after_action)["hit_points"].current == 10 + restored
      end
    end

    test "an action with during must be performed in one of its events", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(5)})

      assert Characters.perform(system, character, "spend_hit_die") ==
               {:error, {:not_available_during, "spend_hit_die", ["short_rest"], nil}}

      assert Characters.perform(system, character, "spend_hit_die", during: "long_rest") ==
               {:error, {:not_available_during, "spend_hit_die", ["short_rest"], "long_rest"}}
    end

    test "an action without during may be performed any time", %{system: system} do
      character = Fixture.character(resource_usage: %{"hit_points" => usage(5)})

      assert {:ok, _, _} = Characters.perform(system, character, "second_wind")

      assert {:ok, _, _} =
               Characters.perform(system, character, "second_wind", during: "long_rest")
    end

    test "an unaffordable spend changes nothing", %{system: system} do
      character = Fixture.character(resource_usage: %{"second_wind" => usage(1)})

      assert Characters.perform(system, character, "second_wind") ==
               {:error, {:insufficient_resource, "second_wind", 0}}
    end

    test "an integer amount restores exactly that, with nothing rolled" do
      system =
        modified_system(
          "amount = \"dice(1, 10) + character_trait('character_level').level\"",
          "amount = 4"
        )

      character = Fixture.character(resource_usage: %{"hit_points" => usage(10)})

      assert {:ok, character, %{rolled: nil, restored: 4}} =
               Characters.perform(system, character, "second_wind")

      assert character.resource_usage["hit_points"] == usage(6)
    end

    test "an amount that isn't an integer or dice is an error" do
      system =
        modified_system(
          "amount = \"dice(1, 10) + character_trait('character_level').level\"",
          "amount = \"0.5\""
        )

      assert Characters.perform(system, Fixture.character(), "second_wind") ==
               {:error, {:invalid_restore_amount, "second_wind", {:not_an_amount, 0.5}}}
    end

    test "an unknown action is an error", %{system: system} do
      assert Characters.perform(system, Fixture.character(), "fireball") ==
               {:error, {:unknown_resource_action, "fireball"}}
    end
  end

  # The fixture system with `from` replaced by `to` in its resources file.
  defp modified_system(from, to) do
    {:ok, data} =
      Fixture.load_modified(fn dir ->
        Fixture.replace_in(dir, "concepts/resources.toml", from, to)
      end)

    ExTTRPGDevTest.ClassLevelsFixture.build_system!(data)
  end
end
