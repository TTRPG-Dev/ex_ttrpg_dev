defmodule ExTTRPGDev.CLI.RequiredChoicesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.RequiredChoices
  alias ExTTRPGDev.CLI.Test.TablesSystem
  alias ExTTRPGDev.RuleSystems

  describe "random_resolve/2" do
    test "leaves a table choice it can't roll pending and answers the rest" do
      system = TablesSystem.system!()

      # The choice still names the table, so it's pending, but rolling fails.
      system = %{
        system
        | concept_metadata: Map.delete(system.concept_metadata, {"table", "bond"})
      }

      {character, resolutions} = RequiredChoices.random_resolve(system, TablesSystem.acolyte())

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

      {character, resolutions} =
        RequiredChoices.random_resolve_all(system, TablesSystem.acolyte())

      assert "Boon Feat" in Enum.map(resolutions, & &1.name)

      {_effects, resolved} = Characters.resolved_state(system, character)
      assert {:ok, %{choices: []}} = Characters.pending_choices(system, character, resolved)
      assert RequiredChoices.pending(system, character) == []
    end
  end

  describe "answer_building_choice/4" do
    test "refuses an instantiated character: its root decisions are its concept's" do
      srd = RuleSystems.load_system!("dnd_5e_srd")
      {:ok, wolf} = Characters.instantiate(srd, "creature", "wolf")

      assert RequiredChoices.missing_building_choices(srd, wolf) == []

      assert RequiredChoices.answer_building_choice(srd, wolf, "class", "fighter") ==
               {:error, {:instantiated, "class"}}
    end
  end
end
