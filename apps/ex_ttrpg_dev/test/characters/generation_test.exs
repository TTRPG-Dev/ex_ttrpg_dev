defmodule ExTTRPGDevTest.Characters.Generation do
  use ExUnit.Case, async: true
  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.RuleSystems

  describe "random_decisions/1" do
    setup do
      {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
    end

    test "returns one root decision per character choice", %{system: system} do
      decisions = Characters.random_decisions(system)
      root = Enum.filter(decisions, &(&1.scope == nil))
      assert length(root) == length(system.module.character_building_choices)
    end

    test "root decision choice matches the character_choice concept_type", %{system: system} do
      decisions = Characters.random_decisions(system)

      for %{concept_type: type_id} <- system.module.character_building_choices do
        assert Enum.any?(decisions, &(&1.scope == nil and &1.choice == type_id))
      end
    end

    test "selected root race is not a subrace", %{system: system} do
      decisions = Characters.random_decisions(system)
      root_race = Enum.find(decisions, &(&1.scope == nil and &1.choice == "race"))

      subraces = ~w[hill_dwarf high_elf lightfoot_halfling rock_gnome]

      refute root_race.selection in subraces
    end

    test "equipment choices (grants_to: inventory) produce a decision but do not recurse", %{
      system: system
    } do
      concept_metadata =
        Map.put(system.concept_metadata, {"class", "fighter"}, %{
          "choices" => %{
            "starting_weapon" => %{
              "type" => "equipment",
              "grants_to" => "inventory",
              "options" => ["longsword", "shortsword"]
            }
          }
        })

      system = %{system | concept_metadata: concept_metadata}

      for _ <- 1..10 do
        decisions = Characters.random_decisions(system)

        weapon_decision =
          Enum.find(decisions, fn d ->
            d.scope != nil and elem(d.scope, 0) == "class" and d.choice == "starting_weapon"
          end)

        if weapon_decision do
          assert weapon_decision.selection in ["longsword", "shortsword"]
          # The selected equipment id should not appear as a scope in any decision
          refute Enum.any?(decisions, fn d ->
                   d.scope != nil and elem(d.scope, 1) == weapon_decision.selection
                 end)
        end
      end
    end

    test "races with subraces produce a subrace decision", %{system: system} do
      races_with_subraces = ~w[dwarf elf halfling gnome]

      for _ <- 1..20 do
        decisions = Characters.random_decisions(system)
        root_race = Enum.find(decisions, &(&1.scope == nil and &1.choice == "race"))

        if root_race.selection in races_with_subraces do
          parent_scope = {"race", root_race.selection}
          assert Enum.any?(decisions, &(&1.scope == parent_scope and &1.choice == "subrace"))
        end
      end
    end
  end

  describe "random_character!/1" do
    setup do
      {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
    end

    # Replaces the fighter's choices with `choices`, so every random fighter
    # makes exactly these.
    defp with_fighter_choices(system, choices) do
      meta = Map.put(system.concept_metadata[{"class", "fighter"}], "choices", choices)
      %{system | concept_metadata: Map.put(system.concept_metadata, {"class", "fighter"}, meta)}
    end

    # Makes `id` the only root of `type` random generation can pick: every
    # other root of that type is listed as an option of a marker concept's
    # choice, which makes it a sub-option rather than a root (see
    # root_concept_ids/2).
    defp only_root(system, type, id) do
      others = Characters.root_concept_ids(system.concept_metadata, type) -- [id]
      marker = %{"choices" => %{"other" => %{"type" => type, "options" => others}}}
      metadata = Map.put(system.concept_metadata, {"test", "only_" <> type}, marker)
      %{system | concept_metadata: metadata}
    end

    defp only_class(system, class_id), do: only_root(system, "class", class_id)

    defp random_fighter(system), do: Characters.random_character!(only_class(system, "fighter"))

    defp fighter_selections(character),
      do: for(%{scope: {"class", "fighter"}, selection: s} <- character.decisions, do: s)

    test "keeps the values its choices were made against", %{system: system} do
      character = Characters.random_character!(system)

      assert map_size(character.generated_values) > 0
      assert {_effects, _resolved} = Characters.resolved_state!(system, character)
    end

    test "a concept's same-type choices never select the same option", %{system: system} do
      skill = %{"type" => "skill", "options" => ["athletics", "history"]}
      system = with_fighter_choices(system, %{"skill_1" => skill, "skill_2" => skill})

      for _ <- 1..5 do
        assert Enum.sort(fighter_selections(random_fighter(system))) == ["athletics", "history"]
      end
    end

    test "leaves out options a choice's gate rules out", %{system: system} do
      gated = %{
        "type" => "skill",
        "options" => ["athletics", "history"],
        "option_available_when" => "skill(option).modifier > 100"
      }

      system = with_fighter_choices(system, %{"skill_1" => gated})

      for _ <- 1..3, do: assert(fighter_selections(random_fighter(system)) == [])
    end

    test "a choice without options draws from every concept of its type", %{system: system} do
      system = with_fighter_choices(system, %{"tongue" => %{"type" => "language"}})
      assert [language] = fighter_selections(random_fighter(system))
      assert language in Characters.sub_choice_options(system, %{"type" => "language"})
    end

    test "a random acolyte cleric never takes Insight or Religion from the class list",
         %{system: system} do
      # Human: a half-elf's Skill Versatility could take the cleric's
      # other options first, leaving its second skill choice nothing.
      system = system |> only_class("cleric") |> only_root("race", "human")
      clerics = for _ <- 1..5, do: Characters.random_character!(system)

      for cleric <- clerics do
        assert Enum.any?(cleric.decisions, &(&1.scope == nil and &1.selection == "acolyte"))

        class_skills =
          for %{scope: {"class", "cleric"}, choice: "skill_proficiency" <> _, selection: s} <-
                cleric.decisions,
              do: s

        assert length(class_skills) == 2
        refute "insight" in class_skills
        refute "religion" in class_skills
      end
    end

    test "a random rogue never repeats a skill across its own choices", %{system: system} do
      rogues =
        for _ <- 1..5, do: Characters.random_character!(only_class(system, "rogue"))

      for rogue <- rogues do
        skills =
          for %{scope: {"class", "rogue"}, choice: "skill_proficiency" <> _, selection: s} <-
                rogue.decisions,
              do: s

        assert length(skills) == 4
        assert skills == Enum.uniq(skills)
      end
    end
  end

  describe "Character.gen_character!/2 rolling methods" do
    # The SRD's standard method is 4d6, drop = "lowest". Only one generated
    # node is kept, so it's the only roll to replay.
    test "drop = \"lowest\" sums the highest n - 1 dice" do
      system = RuleSystems.load_system!("dnd_5e_srd")
      key = {"ability", "strength", "base_score"}
      assert %{type: :generated} = system.nodes[key]

      nodes = Map.reject(system.nodes, fn {k, n} -> n.type == :generated and k != key end)
      system = %{system | nodes: nodes}

      for seed <- 1..20 do
        :rand.seed(:exsplus, seed)
        %{generated_values: values} = Character.gen_character!(system)

        # Replay: generation draws the name first, then rolls.
        :rand.seed(:exsplus, seed)
        _name = Faker.Person.name()
        rolls = DiceLib.Basic.roll("4d6")

        assert values == %{key => Enum.sum(rolls) - Enum.min(rolls)}
      end
    end
  end
end
