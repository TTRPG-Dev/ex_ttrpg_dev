defmodule ExTTRPGDev.Characters.UnappliedDecisionsTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDevTest.CreaturesFixture

  setup_all do
    %{system: CreaturesFixture.system!()}
  end

  # A wolf that is also an elf, with the elf's subrace decided, the way a
  # creature's stat block names a race whose mechanics it already includes.
  defp elf_wolf(system, opts \\ []) do
    {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

    decisions =
      wolf.decisions ++
        [
          %Decision{scope: nil, choice: "race", selection: "elf", apply: false},
          %Decision{scope: {"race", "elf"}, choice: "subrace", selection: "high_elf"}
        ] ++ Keyword.get(opts, :more, [])

    %{wolf | decisions: decisions}
  end

  defp resolved(system, character) do
    {_effects, resolved} = Characters.resolved_state!(system, character)
    resolved
  end

  test "an unapplied decision's concept, and those reached through its choices, aren't active",
       %{system: system} do
    active = Characters.active_concepts(system, elf_wolf(system))

    assert MapSet.member?(active, {"creature", "wolf"})
    refute MapSet.member?(active, {"race", "elf"})
    refute MapSet.member?(active, {"race", "high_elf"})
  end

  test "an unapplied decision's concepts contribute nothing", %{system: system} do
    resolved = resolved(system, elf_wolf(system))

    assert resolved[{"ability", "dexterity", "total"}] == 15
    assert resolved[{"ability", "strength", "total"}] == 12
  end

  # Moved from the engine's RequiredChoices, which listed root concepts'
  # required choices before pending_choices/3 did (#337).
  test "an unapplied decision's concept makes no pending choices", %{system: system} do
    {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

    pending_for = fn apply ->
      elf = %Decision{scope: nil, choice: "race", selection: "elf", apply: apply}
      character = %{wolf | decisions: wolf.decisions ++ [elf]}

      {:ok, %{choices: choices}} =
        Characters.pending_choices(system, character, resolved(system, character))

      for %{scope_type: "race", scope_id: id, id: choice} <- choices, do: {id, choice}
    end

    assert {"elf", "subrace"} in pending_for.(true)
    assert pending_for.(false) == []
  end

  test "a concept reached through an applied decision too is applied", %{system: system} do
    character =
      elf_wolf(system, more: [%Decision{scope: nil, choice: "race", selection: "elf"}])

    active = Characters.active_concepts(system, character)

    assert MapSet.member?(active, {"race", "elf"})
    assert MapSet.member?(active, {"race", "high_elf"})
    assert resolved(system, character)[{"ability", "dexterity", "total"}] == 17
  end

  describe "attributed_concepts/2" do
    test "lists an unapplied decision's concept and those its choices reach", %{system: system} do
      assert Characters.attributed_concepts(system, elf_wolf(system)) ==
               MapSet.new([{"race", "elf"}, {"race", "high_elf"}])
    end

    test "is empty for a character whose decisions all apply", %{system: system} do
      {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

      assert Characters.attributed_concepts(system, wolf) == MapSet.new()
    end

    test "leaves out a concept that's active through an applied decision too", %{system: system} do
      character =
        elf_wolf(system, more: [%Decision{scope: nil, choice: "race", selection: "elf"}])

      assert Characters.attributed_concepts(system, character) == MapSet.new()
    end

    test "walks decisions alone when given concept metadata", %{system: system} do
      character = elf_wolf(system)

      assert Characters.attributed_concepts(character.decisions, system.concept_metadata) ==
               Characters.attributed_concepts(system, character)
    end
  end

  describe "starting equipment" do
    setup do
      %{srd: ExTTRPGDev.RuleSystems.load_system!("dnd_5e_srd")}
    end

    defp inventory(srd, decisions) do
      {:ok, %{items: items, errors: []}} = Character.inventory_from_decisions(decisions, srd)
      Enum.map(items, &{&1.concept_type, &1.concept_id})
    end

    test "an unapplied decision's concept grants none", %{srd: srd} do
      acolyte = fn apply ->
        [%Decision{scope: nil, choice: "background", selection: "acolyte", apply: apply}]
      end

      assert inventory(srd, acolyte.(true)) != []
      assert inventory(srd, acolyte.(false)) == []
    end

    test "nor do equipment choices under it", %{srd: srd} do
      fighter = fn apply ->
        [
          %Decision{scope: nil, choice: "class", selection: "fighter", apply: apply},
          %Decision{
            scope: {"class", "fighter"},
            choice: "starting_weapon",
            selection: "longsword"
          }
        ]
      end

      assert {"equipment", "longsword"} in inventory(srd, fighter.(true))
      refute {"equipment", "longsword"} in inventory(srd, fighter.(false))
    end
  end
end
