defmodule ExTTRPGDev.CLI.RollResultTest do
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.{RollResult, Server}
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  defp result(overrides) do
    Map.merge(
      %{
        roll_id: "saving_throw",
        type_id: "saving_throw",
        concept_id: "wisdom",
        source: nil,
        dice: "1d20",
        rolls: [14],
        rolls_by_term: [%{dice: "1d20", rolls: [14]}],
        parts: [%{dice: "1d20", type: nil, rolls: [14], total: 14}],
        bonus: 2,
        total: 16,
        mode: :normal,
        dropped: nil,
        rerolls: [],
        critical: nil,
        modifiers: [],
        situational: [],
        extra_dice: []
      },
      overrides
    )
  end

  describe "serialize/2" do
    test "names the concept and the roll, and leaves out rolls_by_term", %{system: system} do
      data = RollResult.serialize(system, result(%{}))

      assert data == %{
               concept_name: "Wisdom",
               roll_name: "Saving Throw",
               source: nil,
               dice: "1d20",
               rolls: [14],
               parts: [%{dice: "1d20", type: nil, rolls: [14], total: 14}],
               bonus: 2,
               total: 16,
               mode: "normal",
               dropped: nil,
               rerolls: [],
               critical: nil,
               modifiers: [],
               situational: [],
               extra_dice: []
             }
    end

    test "gives a damage roll's typed parts", %{system: system} do
      parts = [
        %{dice: "1d8", type: "slashing", rolls: [5], total: 5},
        %{dice: "2d6", type: "fire", rolls: [3, 4], total: 7}
      ]

      data = RollResult.serialize(system, result(%{dice: "1d8+2d6", parts: parts}))

      assert data.parts == parts
    end

    test "gives what each dice modifier rolled, with its source", %{system: system} do
      data =
        RollResult.serialize(
          system,
          result(%{
            total: 19,
            modifiers: [%{kind: "bonus_dice", value: "1d4", source: {"race", "halfling"}}],
            extra_dice: [
              %{
                kind: "bonus_dice",
                dice: "1d4",
                rolls: [3],
                total: 3,
                source: {"race", "halfling"}
              }
            ]
          })
        )

      source = %{type: "race", id: "halfling", name: "Halfling"}

      assert %{
               total: 19,
               modifiers: [%{kind: "bonus_dice", value: "1d4", source: ^source}],
               extra_dice: [
                 %{kind: "bonus_dice", dice: "1d4", rolls: [3], total: 3, source: ^source}
               ]
             } = data
    end

    test "gives the mode as text and the dropped roll's rolls and total", %{system: system} do
      dropped = %{rolls: [3], rolls_by_term: [%{dice: "1d20", rolls: [3]}], total: 5}

      data =
        RollResult.serialize(
          system,
          result(%{mode: :advantage, dropped: dropped, rerolls: [%{from: 1, to: 14}]})
        )

      assert %{mode: "advantage", dropped: %{rolls: [3], total: 5}} = data
      assert data.rerolls == [%{from: 1, to: 14}]
    end

    test "gives each modifier's source as type, id and name", %{system: system} do
      data =
        RollResult.serialize(
          system,
          result(%{
            modifiers: [%{kind: "reroll_below", value: 2, source: {"race", "halfling"}}],
            situational: [
              %{
                kind: "advantage",
                value: nil,
                source: {"race", "halfling"},
                situation: "against being frightened"
              }
            ]
          })
        )

      halfling = %{type: "race", id: "halfling", name: "Halfling"}
      assert data.modifiers == [%{kind: "reroll_below", value: 2, source: halfling}]

      assert data.situational == [
               %{
                 kind: "advantage",
                 value: nil,
                 situation: "against being frightened",
                 source: halfling
               }
             ]

      assert {:ok, _} = Jason.encode(data)
    end

    test "falls back to IDs for concepts without a name", %{system: system} do
      system = update_in(system.concept_metadata[{"race", "halfling"}], &Map.delete(&1, "name"))

      data =
        RollResult.serialize(
          system,
          result(%{modifiers: [%{kind: "advantage", value: nil, source: {"race", "halfling"}}]})
        )

      assert [%{source: %{name: "halfling"}}] = data.modifiers
    end
  end

  describe "characters.roll" do
    setup %{system: system} do
      base = Character.gen_character!(system)
      slug = "roll_result_test_#{System.unique_integer([:positive])}"

      character = %{
        base
        | decisions: [
            %Decision{scope: nil, choice: "race", selection: "halfling"},
            %Decision{
              scope: {"race", "halfling"},
              choice: "subrace",
              selection: "lightfoot_halfling"
            }
          ],
          metadata: %{base.metadata | slug: slug}
      }

      Characters.save_character!(character)
      on_exit(fn -> Characters.delete_character(slug) end)
      %{slug: slug}
    end

    test "reports the applied and situational modifiers", %{slug: slug} do
      {response, _state} =
        Server.handle_command(
          %{
            "command" => "characters.roll",
            "character" => slug,
            "roll" => "saving_throw",
            "concept" => "wisdom"
          },
          %{pending: %{}, next_id: 1}
        )

      data = response.data
      halfling = %{type: "race", id: "halfling", name: "Halfling"}

      assert %{roll_name: "Saving Throw", concept_name: "Wisdom", mode: "normal"} = data
      assert data.modifiers == [%{kind: "reroll_below", value: 2, source: halfling}]
      assert [%{situation: "against being frightened", source: ^halfling}] = data.situational
    end

    defp roll(slug, roll_id, concept_id, extra \\ %{}) do
      {response, _state} =
        Server.handle_command(
          Map.merge(
            %{
              "command" => "characters.roll",
              "character" => slug,
              "roll" => roll_id,
              "concept" => concept_id
            },
            extra
          ),
          %{pending: %{}, next_id: 1}
        )

      response
    end

    test "rolls a weapon's typed damage, twice over for a critical", %{slug: slug} do
      assert %{data: %{parts: [%{dice: "1d8", type: "slashing"}], critical: nil}} =
               roll(slug, "weapon_damage", "longsword")

      assert %{data: %{dice: "2d8", critical: true, parts: [%{rolls: [_, _]}]}} =
               roll(slug, "weapon_damage", "longsword", %{"critical" => true})

      assert %{data: %{dice: "1d8", critical: false}} =
               roll(slug, "weapon_damage", "longsword", %{"critical" => false})
    end

    test "refuses a critical that isn't a boolean, or one for a roll with a crit range", %{
      slug: slug
    } do
      assert %{status: "error", message: message} =
               roll(slug, "weapon_damage", "longsword", %{"critical" => "yes"})

      assert message =~ ~s|"critical" must be true or false|

      assert %{status: "error", message: message} =
               roll(slug, "weapon_attack", "longsword", %{"critical" => true})

      assert message =~ "decides its own critical"
    end
  end

  test "serialize/2 names the source a spell attack read its bonus from", %{system: system} do
    assert %{source: nil} = RollResult.serialize(system, result(%{}))

    assert %{source: %{type: "class", id: "wizard", name: "Wizard"}} =
             RollResult.serialize(system, result(%{source: {"class", "wizard"}}))
  end
end
