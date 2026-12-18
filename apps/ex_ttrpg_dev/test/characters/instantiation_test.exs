defmodule ExTTRPGDev.Characters.InstantiationTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Decision, Metadata}
  alias ExTTRPGDevTest.{ClassLevelsFixture, CreaturesFixture}

  setup_all do
    %{system: CreaturesFixture.system!()}
  end

  defp resolved(system, character) do
    {_effects, resolved} = Characters.resolved_state!(system, character)
    resolved
  end

  test "a creature's generated values are its fixed values, not rolls", %{system: system} do
    for _ <- 1..5 do
      {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

      assert wolf.generated_values == %{
               {"ability", "strength", "score"} => 12,
               {"ability", "dexterity", "score"} => 15
             }
    end
  end

  test "the creature itself is the first root decision, then its decisions", %{system: system} do
    {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

    assert wolf.decisions == [
             %Decision{scope: nil, choice: "creature", selection: "wolf"},
             %Decision{scope: nil, choice: "size", selection: "medium"}
           ]
  end

  test "a decision the concept doesn't apply is attributed, not applied", %{system: system} do
    {:ok, drow} = Characters.instantiate(system, "creature", "drow")

    assert %Decision{choice: "race", selection: "elf", apply: false} in drow.decisions
    assert Characters.attributed_concepts(system, drow) == MapSet.new([{"race", "elf"}])
    assert resolved(system, drow)[{"ability", "dexterity", "total"}] == 14
  end

  test "the creature's contributes and its decisions' contributes apply", %{system: system} do
    {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")
    {:ok, ogre} = Characters.instantiate(system, "creature", "ogre")

    assert resolved(system, wolf)[{"character_trait", "hit_points", "max"}] == 11
    assert resolved(system, wolf)[{"character_trait", "reach", "feet"}] == 5
    assert resolved(system, wolf)[{"ability", "dexterity", "total"}] == 15

    assert resolved(system, ogre)[{"character_trait", "hit_points", "max"}] == 59
    assert resolved(system, ogre)[{"character_trait", "reach", "feet"}] == 10
  end

  test "the character is named after the creature, in the system's version", %{system: system} do
    {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")

    assert wolf.name == "Wolf"

    assert wolf.metadata == %Metadata{
             slug: "wolf",
             rule_system: "creatures_test",
             rule_system_version: "0.0.1"
           }
  end

  test "an unknown concept is refused", %{system: system} do
    assert Characters.instantiate(system, "creature", "dragon") ==
             {:error, {:unknown_concept, {"creature", "dragon"}}}
  end

  test "a concept without fixed_values can't be instantiated", %{system: system} do
    assert Characters.instantiate(system, "background", "farmer") ==
             {:error, {:not_instantiable, {"background", "farmer"}}}
  end

  test "a malformed starting-equipment spec is reported, not raised" do
    {:ok, data} =
      CreaturesFixture.load_modified(fn dir ->
        CreaturesFixture.replace_in(
          dir,
          "concepts/creatures.toml",
          ~s|decisions = [{choice = "size", selection = "medium"}]|,
          ~s|decisions = [{choice = "size", selection = "medium"}]\nstarting_equipment = [{id = "collar"}]|
        )
      end)

    system = ClassLevelsFixture.build_system!(data)

    assert {:error, {:invalid_starting_equipment, [%{reason: :missing_type_or_id}]}} =
             Characters.instantiate(system, "creature", "wolf")
  end
end
