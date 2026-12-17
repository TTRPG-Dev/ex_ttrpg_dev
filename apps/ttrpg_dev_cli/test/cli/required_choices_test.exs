defmodule ExTTRPGDev.CLI.RequiredChoicesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.CLI.RequiredChoices
  alias ExTTRPGDev.CLI.Test.TablesSystem
  alias ExTTRPGDev.RuleSystem.RuleModule.CharacterChoice
  alias ExTTRPGDev.RuleSystem.Effect
  alias ExTTRPGDev.RuleSystems

  describe "random_resolve/2" do
    test "leaves a table choice it can't roll pending and answers the rest" do
      system = TablesSystem.system!()

      # The choice still names the table, so it's pending, but rolling fails.
      system = %{
        system
        | concept_metadata: Map.delete(system.concept_metadata, {"table", "bond"})
      }

      {:ok, character, resolutions} =
        RequiredChoices.random_resolve(system, TablesSystem.acolyte())

      assert Enum.map(resolutions, & &1.name) == ["boon"]

      assert [%{id: "bond", table: "bond", rows: []}] =
               RequiredChoices.pending(system, character)
    end
  end

  describe "random_resolve_all/2" do
    # A feat pick that's owed only once Strength reaches 11, and a boon
    # table that always rolls Lucky (+1 Strength). Answering the required
    # boon makes the library's feat pick pending.
    defp system_with_a_boon_unlocked_pick do
      system = TablesSystem.system!()

      metadata =
        system.concept_metadata
        |> put_in([{"table", "boon"}, "entries"], [
          %{"type" => "feat", "id" => "lucky"},
          %{"type" => "feat", "id" => "lucky"}
        ])
        |> Map.put({"character_progression", "boon_feat"}, %{
          "name" => "Boon Feat",
          "type" => "feat",
          "required_count" => "ability('strength').total - 10"
        })

      %{system | concept_metadata: metadata}
    end

    test "answers choices one resolver's answers make pending for the other" do
      system = system_with_a_boon_unlocked_pick()

      {:ok, character, resolutions} =
        RequiredChoices.random_resolve_all(system, TablesSystem.acolyte())

      assert "Boon Feat" in Enum.map(resolutions, & &1.name)

      {_effects, resolved} = Characters.resolved_state!(system, character)
      assert {:ok, %{choices: []}} = Characters.pending_choices(system, character, resolved)
      assert RequiredChoices.pending(system, character) == []
    end
  end

  describe "pending/2" do
    test "lists a missing required building choice with the builder's options" do
      system = TablesSystem.system!()

      assert [
               %{
                 id: "background",
                 building_choice: true,
                 name: "Background",
                 options: [%{id: "acolyte"}]
               } = choice
             ] = RequiredChoices.pending(system, TablesSystem.without_background())

      refute Map.has_key?(choice, :scope_type)
    end

    test "lists a built character's missing building choice even when it chose an instantiable concept" do
      system = TablesSystem.system!()
      feat_choice = %CharacterChoice{concept_type: "feat", required: true}

      system =
        system
        |> put_in([Access.key!(:module), Access.key!(:character_building_choices)], [
          %CharacterChoice{concept_type: "background", required: true},
          feat_choice
        ])
        |> put_in(
          [Access.key!(:concept_metadata), {"background", "acolyte"}, "fixed_values"],
          %{"ability('strength').score" => 10}
        )

      assert RequiredChoices.missing_building_choices(system, TablesSystem.acolyte()) == [
               feat_choice
             ]

      assert [%{id: "feat", building_choice: true} | _] =
               RequiredChoices.pending(system, TablesSystem.acolyte())
    end

    test "leaves out the required choices of a concept attributed but not applied" do
      srd = RuleSystems.load_system!("dnd_5e_srd")
      {:ok, wolf} = Characters.instantiate(srd, "creature", "wolf")

      pending_for = fn apply ->
        elf = %Decision{scope: nil, choice: "race", selection: "elf", apply: apply}

        for %{scope_type: type, scope_id: id, id: choice} <-
              RequiredChoices.pending(srd, %{wolf | decisions: wolf.decisions ++ [elf]}),
            do: {type, id, choice}
      end

      assert {"race", "elf", "subrace"} in pending_for.(true)
      assert pending_for.(false) == []
    end

    test "leaves out a missing building choice that isn't required" do
      system = TablesSystem.system!()
      choices = Enum.map(system.module.character_building_choices, &%{&1 | required: false})
      system = put_in(system.module.character_building_choices, choices)

      assert RequiredChoices.pending(system, TablesSystem.without_background()) == []
    end
  end

  describe "random_resolve_all/2 and building choices" do
    test "makes a missing building choice, then the required choices it brings" do
      system = TablesSystem.system!()

      {:ok, character, resolutions} =
        RequiredChoices.random_resolve_all(system, TablesSystem.without_background())

      assert [%{name: "Background", concept_type: "background", selection_id: "acolyte"} | rest] =
               resolutions

      assert Enum.map(rest, & &1.name) |> Enum.sort() == ["bond", "boon"]
      assert %{scope: nil, choice: "background", selection: "acolyte"} = hd(character.decisions)
      assert RequiredChoices.pending(system, character) == []
    end

    test "stops at a building choice whose answer leaves the character unevaluable" do
      # The acolyte, the only background, brings a contribution that fails
      # to evaluate (`item.` is only read for inventory items). A level node
      # makes answering the background evaluate the character (to recompute
      # its pending choice slots), before the library's resolution would.
      broken = %Effect{
        source: {"background", "acolyte"},
        target: {"ability", "strength", "total"},
        value: "item.charges"
      }

      system = TablesSystem.system!()
      system = %{system | effects: system.effects ++ [broken]}
      system = put_in(system.module.level_node, "ability('strength').total")

      assert {:error, {:evaluation_failed, _reason}} =
               RequiredChoices.random_resolve_all(system, TablesSystem.without_background())
    end
  end

  describe "answer_building_choice/4" do
    test "recomputes the progression slots the new concept brings" do
      srd = RuleSystems.load_system!("dnd_5e_srd")
      built = Characters.random_character!(srd)

      classless = %{
        built
        | decisions: Enum.reject(built.decisions, &class_decision?/1),
          pending_choice_slots: []
      }

      {:ok, wizard, _inventory_errors} =
        RequiredChoices.answer_building_choice(srd, classless, "class", "wizard")

      {:ok, %{slots: slots}} = Characters.compute_pending_choice_slots(srd, wizard)
      assert slots != []
      assert wizard.pending_choice_slots == slots
    end

    test "refuses an instantiated character: its root decisions are its concept's" do
      srd = RuleSystems.load_system!("dnd_5e_srd")
      {:ok, wolf} = Characters.instantiate(srd, "creature", "wolf")

      assert RequiredChoices.missing_building_choices(srd, wolf) == []

      assert RequiredChoices.answer_building_choice(srd, wolf, "class", "fighter") ==
               {:error, {:instantiated, "class"}}
    end
  end

  defp class_decision?(%{scope: nil, choice: "class"}), do: true
  defp class_decision?(%{scope: {"class", _id}}), do: true
  defp class_decision?(_decision), do: false
end
