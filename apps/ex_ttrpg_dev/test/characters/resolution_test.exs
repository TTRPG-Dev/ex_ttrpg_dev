defmodule ExTTRPGDevTest.Characters.Resolution do
  use ExUnit.Case, async: true
  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.{Effect, InventoryRules}
  alias ExTTRPGDev.RuleSystems
  alias ExTTRPGDevTest.TablesFixture

  describe "auto_resolve_pending/2" do
    setup do
      system = RuleSystems.load_system!("dnd_5e_srd")
      decisions = Characters.random_decisions(system)
      character = Character.gen_character!(system, decisions)

      {:ok, %{slots: slots, errors: []}} =
        Characters.compute_pending_choice_slots(system, character)

      character = %{character | pending_choice_slots: slots}
      %{system: system, character: character}
    end

    test "clears all level-1 pending choices for a fresh character", %{
      system: system,
      character: character
    } do
      {:ok, resolved_character} = Characters.auto_resolve_pending(system, character)

      all_effects = Characters.active_effects(system, resolved_character)

      resolved =
        ExTTRPGDev.RuleSystem.Evaluator.evaluate!(
          system,
          resolved_character.generated_values,
          all_effects
        )

      {:ok, %{choices: choices, errors: []}} =
        Characters.pending_choices(system, resolved_character, resolved)

      level_1_pending =
        Enum.filter(choices, fn c ->
          c.type == :pending and c[:earned_at_level] in [nil, 1]
        end)

      assert level_1_pending == []
    end

    test "is a no-op when called again after all level-1 choices are resolved", %{
      system: system,
      character: character
    } do
      {:ok, resolved_once} = Characters.auto_resolve_pending(system, character)
      {:ok, resolved_twice} = Characters.auto_resolve_pending(system, resolved_once)
      assert resolved_once == resolved_twice
    end

    test "selection progressions add decisions pointing to valid concepts", %{
      system: system,
      character: character
    } do
      {:ok, resolved_character} = Characters.auto_resolve_pending(system, character)

      resolved_character.decisions
      |> Enum.filter(fn d -> match?({"character_progression", _}, d.scope) end)
      |> Enum.each(fn decision ->
        {"character_progression", prog_id} = decision.scope
        meta = system.concept_metadata[{"character_progression", prog_id}]

        if meta && Map.has_key?(meta, "type") do
          concept_type = meta["type"]

          assert system.concept_metadata[{concept_type, decision.selection}] != nil,
                 "selection #{inspect(decision.selection)} not found in #{concept_type} concepts"
        end
      end)
    end
  end

  describe "random_resolve_all/2" do
    setup do
      system = RuleSystems.load_system!("dnd_5e_srd")
      decisions = Characters.random_decisions(system)
      character = Character.gen_character!(system, decisions)

      {:ok, %{slots: slots, errors: []}} =
        Characters.compute_pending_choice_slots(system, character)

      {:ok, character} =
        Characters.auto_resolve_pending(system, %{character | pending_choice_slots: slots})

      # Award XP to level 2 to generate HP pending choices
      xp_target = {"character_trait", "experience_points", "total"}

      character = %{
        character
        | effects: character.effects ++ [%Effect{target: xp_target, value: 300}]
      }

      {:ok, %{slots: slots, errors: []}} =
        Characters.compute_pending_choice_slots(system, character)

      character = %{character | pending_choice_slots: slots}

      %{system: system, character: character}
    end

    test "returns updated character with no pending choices", %{
      system: system,
      character: character
    } do
      {:ok, resolved, _resolutions} = Characters.random_resolve_all(system, character)

      all_effects = Characters.active_effects(system, resolved)

      resolved_map =
        ExTTRPGDev.RuleSystem.Evaluator.evaluate!(system, resolved.generated_values, all_effects)

      {:ok, %{choices: choices, errors: []}} =
        Characters.pending_choices(system, resolved, resolved_map)

      assert Enum.filter(choices, &(&1.type == :pending)) == []
    end

    test "returns a resolution entry for each resolved choice", %{
      system: system,
      character: character
    } do
      all_effects = Characters.active_effects(system, character)

      resolved_map =
        ExTTRPGDev.RuleSystem.Evaluator.evaluate!(system, character.generated_values, all_effects)

      {:ok, %{choices: choices, errors: []}} =
        Characters.pending_choices(system, character, resolved_map)

      pending_before = Enum.filter(choices, &(&1.type == :pending))

      {:ok, _resolved, resolutions} = Characters.random_resolve_all(system, character)

      assert length(resolutions) >= length(pending_before)
    end

    test "selection resolutions carry a concept_type and selection_id", %{
      system: system,
      character: character
    } do
      {:ok, _resolved, resolutions} = Characters.random_resolve_all(system, character)

      selection_resolutions = Enum.filter(resolutions, &(&1.selection_id != nil))

      Enum.each(selection_resolutions, fn r ->
        assert r.concept_type != nil
        assert system.concept_metadata[{r.concept_type, r.selection_id}] != nil
      end)
    end

    test "value resolutions carry a rolled_value and method", %{
      system: system,
      character: character
    } do
      {:ok, _resolved, resolutions} = Characters.random_resolve_all(system, character)

      value_resolutions = Enum.filter(resolutions, &(&1.rolled_value != nil))

      Enum.each(value_resolutions, fn r ->
        assert is_integer(r.rolled_value) and r.rolled_value > 0
        assert r.method in ["rolled", "average"]
      end)
    end
  end

  describe "random_resolve_all/2 and inventory choices" do
    # The tables fixture, with a feat picked through feat_pick whose kit
    # choice grants an item.
    setup do
      {:ok, rules} =
        InventoryRules.from_map(%{
          "inventory_type" => %{
            "equipment" => %{
              "activation_field" => "equipped",
              "schema" => %{"equipped" => %{"type" => "boolean", "default" => false}}
            }
          }
        })

      system = TablesFixture.system!()

      metadata =
        system.concept_metadata
        |> Map.put({"equipment", "lantern"}, %{"name" => "Lantern"})
        |> put_in([{"feat", "lucky"}, "choices"], %{
          "kit" => %{"type" => "equipment", "options" => ["lantern"], "grants_to" => "inventory"}
        })

      %{system: %{system | concept_metadata: metadata, inventory_rules: rules}}
    end

    test "adds the item an inventory choice it answers grants", %{system: system} do
      character = %Character{
        name: "Test",
        generated_values: %{{"ability", "strength", "score"} => 10},
        decisions: [
          %Decision{
            scope: {"character_progression", "feat_pick"},
            choice: "choice_1",
            selection: "lucky"
          }
        ],
        metadata: %Metadata{
          slug: "test",
          rule_system: "tables_test",
          rule_system_version: "0.0.1"
        }
      }

      {:ok, updated, _resolutions} = Characters.random_resolve_all(system, character)

      assert %Decision{selection: "lantern"} =
               Enum.find(updated.decisions, &(&1.scope == {"feat", "lucky"}))

      assert [%{concept_type: "equipment", concept_id: "lantern"}] = updated.inventory
    end
  end
end
