defmodule ExTTRPGDev.Characters.ConceptChainTest do
  # Single-value fields read through a chain of same-type concepts, the
  # most specific one setting the field winning (#250, folded into #284).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDevTest.ConceptChainsFixture, as: Fixture

  setup_all do
    %{system: Fixture.system!()}
  end

  describe "concept_chain/3" do
    test "is the root concept, then each same-type concept chosen under it", %{system: system} do
      character =
        Fixture.character("elf", [
          {"elf", "subrace", "sprite_elf"},
          {"sprite_elf", "clan", "thimble_clan"}
        ])

      assert Characters.concept_chain(system, character, "race") ==
               ["elf", "sprite_elf", "thimble_clan"]
    end

    test "is the root alone when nothing refines it", %{system: system} do
      assert Characters.concept_chain(system, Fixture.character("wanderer"), "race") ==
               ["wanderer"]

      assert Characters.concept_chain(system, Fixture.character("elf"), "race") == ["elf"]
    end

    test "is empty without a root decision of the type", %{system: system} do
      character = %{Fixture.character("elf") | decisions: []}
      assert Characters.concept_chain(system, character, "race") == []
    end

    test "is of one type only", %{system: system} do
      assert Characters.concept_chain(system, Fixture.character("elf"), "background") ==
               ["giant_raised"]
    end

    test "ignores an answer for a concept the character didn't choose", %{system: system} do
      character = Fixture.character("elf", [{"sprite_elf", "clan", "thimble_clan"}])
      assert Characters.concept_chain(system, character, "race") == ["elf"]
    end
  end

  describe "chain_field/4" do
    test "a subrace without the field has its root race's value", %{system: system} do
      character = Fixture.character("elf", [{"elf", "subrace", "high_elf"}])

      assert Characters.chain_field(system, character, "race", "size") == {:ok, "Medium"}
      assert Characters.chain_field(system, character, "race", "speed") == {:ok, 30}
    end

    test "a subrace with the field has its own", %{system: system} do
      wood_elf = Fixture.character("elf", [{"elf", "subrace", "wood_elf"}])
      sprite_elf = Fixture.character("elf", [{"elf", "subrace", "sprite_elf"}])

      assert Characters.chain_field(system, wood_elf, "race", "speed") == {:ok, 35}
      assert Characters.chain_field(system, wood_elf, "race", "size") == {:ok, "Medium"}
      assert Characters.chain_field(system, sprite_elf, "race", "size") == {:ok, "Small"}
    end

    test "the most specific concept setting the field wins", %{system: system} do
      character =
        Fixture.character("elf", [
          {"elf", "subrace", "sprite_elf"},
          {"sprite_elf", "clan", "thimble_clan"}
        ])

      assert Characters.chain_field(system, character, "race", "size") == {:ok, "Tiny"}
      assert Characters.chain_field(system, character, "race", "speed") == {:ok, 30}
    end

    test "is :error when no concept in the chain sets the field", %{system: system} do
      assert Characters.chain_field(system, Fixture.character("wanderer"), "race", "size") ==
               :error
    end

    test "never reads another type's chain", %{system: system} do
      character = %{
        Fixture.character("wanderer")
        | decisions: [%Decision{scope: nil, choice: "background", selection: "giant_raised"}]
      }

      assert Characters.chain_field(system, character, "race", "size") == :error
      assert Characters.chain_field(system, character, "background", "size") == {:ok, "Medium"}
    end
  end
end
