defmodule ExTTRPGDev.CLI.RequiredChoicesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.CLI.RequiredChoices
  alias ExTTRPGDev.CLI.Test.TablesSystem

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
end
