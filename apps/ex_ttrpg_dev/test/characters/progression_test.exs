defmodule ExTTRPGDevTest.Characters.Progression do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystem.RuleModule
  alias ExTTRPGDev.RuleSystems
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  defp minimal_system(effects, concept_metadata) do
    %ExTTRPGDev.RuleSystems.LoadedSystem{
      module: nil,
      graph: nil,
      nodes: %{},
      rolling_methods: %{},
      effects: effects,
      concept_metadata: concept_metadata
    }
  end

  defp minimal_character(decisions) do
    %Character{
      name: "Test",
      generated_values: %{},
      effects: [],
      decisions: decisions,
      metadata: %ExTTRPGDev.Characters.Metadata{slug: "test", rule_system: "dnd_5e_srd"}
    }
  end

  # Happy-path helper: asserts there were no expression-evaluation errors and
  # returns just the choices list. Malformed-config tests call
  # `Characters.pending_choices/3` directly to inspect `:errors`.
  defp pending_choices!(system, character, resolved) do
    assert {:ok, %{choices: choices, errors: []}} =
             Characters.pending_choices(system, character, resolved)

    choices
  end

  # Happy-path helper: see `pending_choices!/3`.
  defp pending_choice_slots!(system, character) do
    assert {:ok, %{slots: slots, errors: []}} =
             Characters.compute_pending_choice_slots(system, character)

    slots
  end

  describe "pending_choices/3" do
    @level_binding %{{"character_trait", "character_level", "level"} => 3}

    @hp_progression %{
      "name" => "Hit Points",
      "required_count" => "character_trait('character_level').level - 1",
      "effect_target" => "character_trait('max_hit_points').points"
    }

    @spend_xp_progression %{
      "name" => "Spend XP",
      "available_when" => "character_trait('experience_points').total",
      "effect_target" => "skill('athletics').modifier"
    }

    defp progression_system(progressions) do
      minimal_system(
        [],
        Map.new(progressions, fn {id, meta} ->
          {{"character_progression", id}, meta}
        end)
      )
    end

    test "returns empty list when no character_progression concepts exist" do
      system = minimal_system([], %{})
      assert pending_choices!(system, minimal_character([]), %{}) == []
    end

    test "returns a pending entry when required slots exceed decisions made" do
      system = progression_system(%{"hp_per_level" => @hp_progression})
      # level 3 → required 2, decisions made 0 → 2 pending
      [entry] = pending_choices!(system, minimal_character([]), @level_binding)
      assert entry.type == :pending
      assert entry.id == "hp_per_level"
      assert entry.name == "Hit Points"
      assert entry.count == 2
      assert entry.effect_target == "character_trait('max_hit_points').points"
    end

    test "reduces pending count by decisions already made for that progression" do
      system = progression_system(%{"hp_per_level" => @hp_progression})

      decisions = [
        %Decision{
          scope: {"character_progression", "hp_per_level"},
          choice: "choice_1",
          selection: "rolled"
        }
      ]

      # level 3 → required 2, made 1 → 1 pending
      [entry] = pending_choices!(system, minimal_character(decisions), @level_binding)
      assert entry.count == 1
    end

    test "returns empty when all required slots are filled" do
      system = progression_system(%{"hp_per_level" => @hp_progression})

      decisions = [
        %Decision{
          scope: {"character_progression", "hp_per_level"},
          choice: "choice_1",
          selection: "rolled"
        },
        %Decision{
          scope: {"character_progression", "hp_per_level"},
          choice: "choice_2",
          selection: "average"
        }
      ]

      # level 3 → required 2, made 2 → empty
      assert pending_choices!(system, minimal_character(decisions), @level_binding) == []
    end

    test "does not count decisions scoped to a different progression" do
      system =
        progression_system(%{"hp_per_level" => @hp_progression, "other" => @hp_progression})

      decisions = [
        %Decision{
          scope: {"character_progression", "other"},
          choice: "choice_1",
          selection: "rolled"
        }
      ]

      result = pending_choices!(system, minimal_character(decisions), @level_binding)
      hp_entry = Enum.find(result, &(&1.id == "hp_per_level"))
      assert hp_entry.count == 2
    end

    test "reports a structured error for required_count when formula binding is missing" do
      system = progression_system(%{"hp_per_level" => @hp_progression})

      assert {:ok, %{choices: [], errors: [error]}} =
               Characters.pending_choices(system, minimal_character([]), %{})

      assert %{
               progression_id: "hp_per_level",
               field: "required_count",
               reason: {:missing_binding, _}
             } =
               error
    end

    test "returns an available entry when available_when is truthy" do
      system = progression_system(%{"spend_xp" => @spend_xp_progression})
      resolved = %{{"character_trait", "experience_points", "total"} => 100}
      [entry] = pending_choices!(system, minimal_character([]), resolved)
      assert entry.type == :available
      assert entry.id == "spend_xp"
      assert entry.effect_target == "skill('athletics').modifier"
    end

    test "returns empty when available_when evaluates to 0" do
      system = progression_system(%{"spend_xp" => @spend_xp_progression})
      resolved = %{{"character_trait", "experience_points", "total"} => 0}
      assert pending_choices!(system, minimal_character([]), resolved) == []
    end

    test "returns empty when available_when evaluates to false" do
      progression =
        Map.put(
          @spend_xp_progression,
          "available_when",
          "character_trait('experience_points').total > 0"
        )

      system = progression_system(%{"spend_xp" => progression})
      resolved = %{{"character_trait", "experience_points", "total"} => 0}
      assert pending_choices!(system, minimal_character([]), resolved) == []
    end

    test "reports a structured error for available_when when formula binding is missing" do
      system = progression_system(%{"spend_xp" => Map.delete(@spend_xp_progression, "name")})

      assert {:ok, %{choices: [], errors: [error]}} =
               Characters.pending_choices(system, minimal_character([]), %{})

      assert %{progression_id: "spend_xp", field: "available_when", reason: {:missing_binding, _}} =
               error
    end

    test "returns empty when progression has neither required_count nor available_when" do
      progression = %{
        "name" => "Inert",
        "effect_target" => "character_trait('max_hit_points').points"
      }

      system = progression_system(%{"inert" => progression})
      assert pending_choices!(system, minimal_character([]), %{}) == []
    end

    test "falls back to id as name when name is not present" do
      progression = Map.delete(@hp_progression, "name")
      system = progression_system(%{"hp_per_level" => progression})
      [entry] = pending_choices!(system, minimal_character([]), @level_binding)
      assert entry.name == "hp_per_level"
    end

    test "resolves roll_reference from the character's applied root decision" do
      concept_metadata = %{
        {"character_progression", "hp_per_level"} =>
          Map.put(@hp_progression, "roll_reference", "class.hit_die"),
        {"class", "fighter"} => %{"hit_die" => "d10"}
      }

      system = minimal_system([], concept_metadata)

      roll = fn apply ->
        decisions = [%Decision{scope: nil, choice: "class", selection: "fighter", apply: apply}]
        [entry] = pending_choices!(system, minimal_character(decisions), @level_binding)
        entry.roll
      end

      assert roll.(true) == "d10"
      # A concept attributed but not applied lends the roll nothing.
      assert roll.(false) == nil
    end

    test "roll is nil when roll_reference has no matching decision on the character" do
      concept_metadata = %{
        {"character_progression", "hp_per_level"} =>
          Map.put(@hp_progression, "roll_reference", "class.hit_die")
      }

      system = minimal_system([], concept_metadata)
      [entry] = pending_choices!(system, minimal_character([]), @level_binding)
      assert entry.roll == nil
    end

    test "roll is nil when no roll_reference is declared" do
      system = progression_system(%{"hp_per_level" => @hp_progression})
      [entry] = pending_choices!(system, minimal_character([]), @level_binding)
      assert entry.roll == nil
    end

    test "returns entries for multiple progressions" do
      other = %{
        "name" => "Other",
        "required_count" => "character_trait('character_level').level - 1",
        "effect_target" => "skill('athletics').modifier"
      }

      system = progression_system(%{"hp_per_level" => @hp_progression, "other" => other})
      result = pending_choices!(system, minimal_character([]), @level_binding)
      assert Enum.map(result, & &1.id) |> Enum.sort() == ["hp_per_level", "other"]
    end

    @cantrip_progression %{
      "name" => "Cantrip",
      "required_count" => "2",
      "type" => "spell",
      "filter" => %{
        "level" => 0,
        "active_in" => %{"field" => "classes", "type" => "class"}
      }
    }

    @spell_type %RuleModule.ConceptType{id: "spell", level_field: "spell_level"}

    @spell_meta %{
      {"spell", "fire_bolt"} => %{"spell_level" => 0, "classes" => ["wizard"]},
      {"spell", "mage_hand"} => %{"spell_level" => 0, "classes" => ["wizard"]},
      {"spell", "cure_wounds"} => %{"spell_level" => 1, "classes" => ["cleric"]},
      {"spell", "sacred_flame"} => %{"spell_level" => 0, "classes" => ["cleric"]}
    }

    defp spell_system(progressions, spell_meta) do
      system =
        minimal_system(
          [],
          Map.merge(
            Map.new(progressions, fn {id, meta} -> {{"character_progression", id}, meta} end),
            spell_meta
          )
        )

      %{system | module: %RuleModule{concept_types: [@spell_type]}}
    end

    test "spell progression includes options filtered by level and active class" do
      system = spell_system(%{"cantrips" => @cantrip_progression}, @spell_meta)

      decisions = [%Decision{scope: nil, choice: "class", selection: "wizard"}]
      [entry] = pending_choices!(system, minimal_character(decisions), %{})

      assert entry.id == "cantrips"
      assert entry.count == 2
      assert entry.effect_target == nil
      assert entry.roll == nil
      assert Enum.sort(entry.options) == ["fire_bolt", "mage_hand"]
    end

    test "spell progression returns no options when no class active" do
      system = spell_system(%{"cantrips" => @cantrip_progression}, @spell_meta)

      [entry] = pending_choices!(system, minimal_character([]), %{})

      assert entry.options == []
    end

    test "spell progression with min/max level filter" do
      progression = %{
        "name" => "Spell",
        "required_count" => "2",
        "type" => "spell",
        "filter" => %{
          "min_level" => 1,
          "max_level_node" => "character_trait('max_spell_level').level",
          "active_in" => %{"field" => "classes", "type" => "class"}
        }
      }

      system = spell_system(%{"spells_known" => progression}, @spell_meta)
      resolved = %{{"character_trait", "max_spell_level", "level"} => 1}
      decisions = [%Decision{scope: nil, choice: "class", selection: "cleric"}]

      [entry] = pending_choices!(system, minimal_character(decisions), resolved)

      assert entry.id == "spells_known"
      assert entry.options == ["cure_wounds"]
    end

    test "field_includes offers only concepts listing that value, whatever is active" do
      progression = %{
        "name" => "Wizard Cantrip",
        "required_count" => "1",
        "type" => "spell",
        "filter" => %{
          "level" => 0,
          "field_includes" => %{"field" => "classes", "value" => "wizard"}
        }
      }

      system = spell_system(%{"wizard_cantrips" => progression}, @spell_meta)

      decisions = [
        %Decision{scope: nil, choice: "class", selection: "cleric"},
        %Decision{scope: nil, choice: "class", selection: "wizard"}
      ]

      [entry] = pending_choices!(system, minimal_character(decisions), %{})

      assert entry.options == ["fire_bolt", "mage_hand"]
    end

    test "selection progression with malformed required_count reports a structured error and no pending choice" do
      progression = Map.put(@cantrip_progression, "required_count", "1 +")
      system = spell_system(%{"cantrips" => progression}, @spell_meta)

      assert {:ok, %{choices: [], errors: [error]}} =
               Characters.pending_choices(system, minimal_character([]), %{})

      assert %{
               progression_id: "cantrips",
               field: "required_count",
               expr: "1 +",
               reason: {:parse_error, _, _}
             } = error
    end

    test "value progression with malformed required_count reports a structured error and no pending choice" do
      progression = Map.put(@hp_progression, "required_count", "1 +")
      system = progression_system(%{"hp_per_level" => progression})

      assert {:ok, %{choices: [], errors: [error]}} =
               Characters.pending_choices(system, minimal_character([]), @level_binding)

      assert %{
               progression_id: "hp_per_level",
               field: "required_count",
               expr: "1 +",
               reason: {:parse_error, _, _}
             } = error
    end

    test "available_when with a malformed expression reports a structured error and no available entry" do
      progression = Map.put(@spend_xp_progression, "available_when", "1 +")
      system = progression_system(%{"spend_xp" => progression})

      assert {:ok, %{choices: [], errors: [error]}} =
               Characters.pending_choices(system, minimal_character([]), %{})

      assert %{
               progression_id: "spend_xp",
               field: "available_when",
               expr: "1 +",
               reason: {:parse_error, _, _}
             } = error
    end

    test "a malformed progression does not block other, well-formed progressions" do
      malformed = Map.put(@cantrip_progression, "required_count", "1 +")

      system =
        spell_system(%{"cantrips" => malformed, "hp_per_level" => @hp_progression}, @spell_meta)

      assert {:ok, %{choices: [choice], errors: [error]}} =
               Characters.pending_choices(system, minimal_character([]), @level_binding)

      assert choice.id == "hp_per_level"
      assert error.progression_id == "cantrips"
    end

    test "spell progression uses pending_choice_slots cap instead of resolved max level" do
      spell_meta =
        Map.merge(@spell_meta, %{
          {"spell", "fireball"} => %{"spell_level" => 3, "classes" => ["cleric"]}
        })

      progression = %{
        "name" => "Spell",
        "required_count" => "2",
        "type" => "spell",
        "filter" => %{
          "min_level" => 1,
          "max_level_node" => "character_trait('max_spell_level').level",
          "active_in" => %{"field" => "classes", "type" => "class"}
        }
      }

      system = spell_system(%{"spells_known" => progression}, spell_meta)
      # resolved says max_spell_level = 3, but the slot was earned when only level 1 was available
      resolved = %{{"character_trait", "max_spell_level", "level"} => 3}
      decisions = [%Decision{scope: nil, choice: "class", selection: "cleric"}]

      pending_choice_slots = [
        %{progression_id: "spells_known", earned_at_level: 1, max_level_cap: 1}
      ]

      character = %{minimal_character(decisions) | pending_choice_slots: pending_choice_slots}
      [entry] = pending_choices!(system, character, resolved)

      # fireball (level 3) should be excluded despite resolved allowing level 3
      assert entry.options == ["cure_wounds"]
    end
  end

  describe "compute_pending_choice_slots/2" do
    setup do
      system = RuleSystems.load_system!("dnd_5e_srd")
      attrs = ~w[strength dexterity constitution wisdom intelligence charisma]
      generated = Map.new(attrs, &{{"ability", &1, "base_score"}, 10})

      decisions = [
        %Decision{scope: nil, choice: "class", selection: "sorcerer"},
        %Decision{scope: nil, choice: "race", selection: "human"},
        %Decision{scope: nil, choice: "background", selection: "acolyte"}
      ]

      character = %Character{
        name: "Test",
        generated_values: generated,
        effects: [],
        decisions: decisions,
        pending_choice_slots: [],
        metadata: %ExTTRPGDev.Characters.Metadata{slug: "test_slots", rule_system: "dnd_5e_srd"}
      }

      {:ok, system: system, character: character}
    end

    test "a recomputed slot keeps the unknown fields of the slot it replaces",
         %{system: system, character: character} do
      [first, second | _] =
        system
        |> pending_choice_slots!(character)
        |> Enum.filter(&(&1.progression_id == "sorcerer_spells"))

      loaded = Map.put(first, :unknown_fields, %{"future_key" => 1})
      character = %{character | pending_choice_slots: [loaded, second]}

      sorcerer_spells =
        system
        |> pending_choice_slots!(character)
        |> Enum.filter(&(&1.progression_id == "sorcerer_spells"))

      # Two identical slots, but only one was loaded with unknown fields.
      assert Enum.count(sorcerer_spells, &Map.has_key?(&1, :unknown_fields)) == 1
      assert %{"future_key" => 1} in Enum.map(sorcerer_spells, &Map.get(&1, :unknown_fields))
    end

    test "level 1 character gets slots with cap 1 for initial spell choices",
         %{system: system, character: character} do
      slots = pending_choice_slots!(system, character)
      sorcerer_spells = Enum.filter(slots, &(&1.progression_id == "sorcerer_spells"))

      # sorcerer starts with 2 spells known at level 1
      assert length(sorcerer_spells) == 2
      assert Enum.all?(sorcerer_spells, &(&1.earned_at_level == 1))
      assert Enum.all?(sorcerer_spells, &(&1.max_level_cap == 1))
    end

    test "higher-level slots get appropriate caps reflecting spell access at that level",
         %{system: system, character: character} do
      # XP for level 5 (6500)
      xp_effect = %Effect{target: {"character_trait", "experience_points", "total"}, value: 6500}
      character = %{character | effects: [xp_effect]}

      slots = pending_choice_slots!(system, character)
      sorcerer_spells = Enum.filter(slots, &(&1.progression_id == "sorcerer_spells"))

      # At level 5, a sorcerer knows 6 spells total; all 6 slots are pending
      assert length(sorcerer_spells) == 6

      # Each slot's cap should reflect the max spell level available when that slot was earned:
      # levels 1-2 cap at 1, levels 3-4 cap at 2, level 5 caps at 3
      caps = Enum.map(sorcerer_spells, & &1.max_level_cap)
      assert caps == [1, 1, 1, 2, 2, 3]
    end

    test "already-decided slots are excluded from result",
         %{system: system, character: character} do
      # Pre-make one spell decision
      spell_decision = %Decision{
        scope: {"character_progression", "sorcerer_spells"},
        choice: "choice_1",
        selection: "fire_bolt"
      }

      character = %{character | decisions: character.decisions ++ [spell_decision]}
      slots = pending_choice_slots!(system, character)
      sorcerer_spells = Enum.filter(slots, &(&1.progression_id == "sorcerer_spells"))

      # 2 total at level 1, minus 1 decided = 1 remaining
      assert length(sorcerer_spells) == 1
    end

    test "returns empty list when no level-capped progressions exist",
         %{system: system, character: character} do
      # Remove all character_progression metadata that has max_level_node
      concept_metadata =
        Map.reject(system.concept_metadata, fn {{type, _id}, meta} ->
          type == "character_progression" and get_in(meta, ["filter", "max_level_node"]) != nil
        end)

      system = %{system | concept_metadata: concept_metadata}
      assert pending_choice_slots!(system, character) == []
    end

    test "malformed required_count on a level-capped progression reports a structured error instead of silently treating it as 0 slots",
         %{system: system, character: character} do
      concept_metadata =
        Map.update!(
          system.concept_metadata,
          {"character_progression", "sorcerer_spells"},
          &Map.put(&1, "required_count", "1 +")
        )

      system = %{system | concept_metadata: concept_metadata}

      assert {:ok, %{slots: slots, errors: errors}} =
               Characters.compute_pending_choice_slots(system, character)

      refute Enum.any?(slots, &(&1.progression_id == "sorcerer_spells"))

      assert [
               %{
                 progression_id: "sorcerer_spells",
                 field: "required_count",
                 reason: {:parse_error, _, _}
               }
             ] =
               errors
    end
  end

  describe "compute_pending_choice_slots/2 with a malformed module.level_node" do
    test "reports a structured error and returns no slots when level_node has no node references" do
      system = %ExTTRPGDev.RuleSystems.LoadedSystem{
        module: %RuleModule{level_node: "1 + 1"},
        graph: nil,
        nodes: %{},
        rolling_methods: %{},
        effects: [],
        concept_metadata: %{}
      }

      character = minimal_character([])

      assert {:ok,
              %{
                slots: [],
                errors: [
                  %{
                    progression_id: nil,
                    field: "module.level_node",
                    expr: "1 + 1",
                    reason: :no_node_references
                  }
                ]
              }} = Characters.compute_pending_choice_slots(system, character)
    end
  end

  describe "requires filtering in concept_options/4" do
    setup do
      {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
    end

    defp feat_options(system, str_score) do
      meta = %{"type" => "feat", "required_count" => "1"}
      resolved = %{{"ability", "strength", "total_score"} => str_score}
      Characters.concept_options(meta, system, MapSet.new(), resolved)
    end

    test "grappler requires STR >= 13 and ability_score_improvement is always available",
         %{system: system} do
      below = feat_options(system, 12)
      refute "grappler" in below
      assert "ability_score_improvement" in below

      assert "grappler" in feat_options(system, 13)
    end
  end

  describe "pc_available filtering in concept_options/4" do
    @feat_progression %{"type" => "feat", "required_count" => "1"}

    test "leaves out a concept with pc_available = false" do
      concept_metadata = %{
        {"feat", "alert"} => %{"name" => "Alert"},
        {"feat", "pack_tactics"} => %{"name" => "Pack Tactics", "pc_available" => false},
        {"feat", "lucky"} => %{"name" => "Lucky", "pc_available" => true}
      }

      system = %LoadedSystem{concept_metadata: concept_metadata}

      assert Characters.concept_options(@feat_progression, system, MapSet.new(), %{}) ==
               ["alert", "lucky"]
    end
  end

  describe "pending sub-choices from selected progression concepts" do
    @asi_progression %{
      "name" => "ASI or Feat",
      "required_count" => "1",
      "type" => "feat"
    }

    @asi_feat_meta %{
      "name" => "Ability Score Improvement",
      "choices" => %{
        "asi_point_1" => %{
          "type" => "ability",
          "contributes_field" => "total_score",
          "contributes_value" => 1
        },
        "asi_point_2" => %{
          "type" => "ability",
          "contributes_field" => "total_score",
          "contributes_value" => 1
        }
      }
    }

    @ability_meta %{
      {"ability", "strength"} => %{"name" => "Strength"},
      {"ability", "dexterity"} => %{"name" => "Dexterity"}
    }

    defp asi_system do
      concept_metadata =
        Map.merge(
          %{
            {"character_progression", "asi_or_feat"} => @asi_progression,
            {"feat", "ability_score_improvement"} => @asi_feat_meta
          },
          @ability_meta
        )

      %ExTTRPGDev.RuleSystems.LoadedSystem{
        module: nil,
        graph: nil,
        nodes: %{},
        rolling_methods: %{},
        effects: [],
        concept_metadata: concept_metadata
      }
    end

    defp asi_character(decisions) do
      %Character{
        name: "Test",
        generated_values: %{},
        effects: [],
        decisions: decisions,
        metadata: %ExTTRPGDev.Characters.Metadata{slug: "test", rule_system: "dnd_5e_srd"}
      }
    end

    test "no sub-choices when feat has not been selected" do
      system = asi_system()
      choices = pending_choices!(system, asi_character([]), %{})

      sub = Enum.filter(choices, &Map.has_key?(&1, :scope_type))
      assert sub == []
    end

    defp asi_sub_choices do
      decisions = [
        %Decision{
          scope: {"character_progression", "asi_or_feat"},
          choice: "choice_1",
          selection: "ability_score_improvement"
        }
      ]

      choices = pending_choices!(asi_system(), asi_character(decisions), %{})
      Enum.filter(choices, &Map.has_key?(&1, :scope_type))
    end

    test "two sub-choices appear after selecting ability_score_improvement" do
      sub = asi_sub_choices()
      assert length(sub) == 2
      assert Enum.map(sub, & &1.id) |> Enum.sort() == ["asi_point_1", "asi_point_2"]
    end

    test "sub-choices carry correct scope and options" do
      [c | _] = asi_sub_choices()
      assert c.scope_type == "feat"
      assert c.scope_id == "ability_score_improvement"
      assert Enum.sort(c.options) == ["dexterity", "strength"]
    end

    test "sub-choice options are limited to the choice's options list" do
      system = asi_system()

      system = %{
        system
        | concept_metadata:
            put_in(
              system.concept_metadata,
              [{"feat", "ability_score_improvement"}, "choices", "asi_point_1", "options"],
              ["strength"]
            )
      }

      decisions = [
        %Decision{
          scope: {"character_progression", "asi_or_feat"},
          choice: "choice_1",
          selection: "ability_score_improvement"
        }
      ]

      choices = pending_choices!(system, asi_character(decisions), %{})
      point_1 = Enum.find(choices, &(&1.id == "asi_point_1"))

      assert point_1.options == ["strength"]
    end

    test "sub-choice count decreases as decisions are resolved" do
      decisions = [
        %Decision{
          scope: {"character_progression", "asi_or_feat"},
          choice: "choice_1",
          selection: "ability_score_improvement"
        },
        %Decision{
          scope: {"feat", "ability_score_improvement"},
          choice: "asi_point_1",
          selection: "strength"
        }
      ]

      choices = pending_choices!(asi_system(), asi_character(decisions), %{})

      sub = Enum.filter(choices, &Map.has_key?(&1, :scope_type))
      assert length(sub) == 1
      assert hd(sub).id == "asi_point_2"
    end

    test "no sub-choices remain after all points resolved" do
      decisions = [
        %Decision{
          scope: {"character_progression", "asi_or_feat"},
          choice: "choice_1",
          selection: "ability_score_improvement"
        },
        %Decision{
          scope: {"feat", "ability_score_improvement"},
          choice: "asi_point_1",
          selection: "strength"
        },
        %Decision{
          scope: {"feat", "ability_score_improvement"},
          choice: "asi_point_2",
          selection: "dexterity"
        }
      ]

      choices = pending_choices!(asi_system(), asi_character(decisions), %{})

      sub = Enum.filter(choices, &Map.has_key?(&1, :scope_type))
      assert sub == []
    end
  end
end
