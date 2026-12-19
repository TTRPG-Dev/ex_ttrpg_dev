defmodule ExTTRPGDev.CLI.ActivationTest do
  # `characters.inventory.add`, `.set` and `characters.activate` hold
  # items to their concepts' activation requirements, and report a refusal
  # and the consequence it cost (#285).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.CLI.Test.ActivationSystem
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @neutral "activation-neutral"
  @lawful "activation-lawful"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  setup do
    ActivationSystem.install!()
    Characters.save_character!(ActivationSystem.acolyte(@neutral, "true_neutral"), true)
    Characters.save_character!(ActivationSystem.acolyte(@lawful, "lawful_good"), true)

    on_exit(fn ->
      Characters.delete_character(@neutral)
      Characters.delete_character(@lawful)
      RuleSystems.delete_system(ActivationSystem.slug())
    end)

    :ok
  end

  defp add(slug, id, fields \\ %{}) do
    run(%{
      "command" => "characters.inventory.add",
      "character" => slug,
      "type" => "equipment",
      "id" => id,
      "fields" => fields
    })
  end

  defp set(slug, index, field, value) do
    run(%{
      "command" => "characters.inventory.set",
      "character" => slug,
      "index" => index,
      "field" => field,
      "value" => value
    })
  end

  defp fields(slug), do: Enum.map(Characters.load_character!(slug).inventory, & &1.fields)

  describe "a refusal without a consequence" do
    test "set is an error that names the requirement, and saves nothing" do
      assert add(@lawful, "naveket").status == "ok"

      assert set(@lawful, 0, "equipped", true) == %{
               status: "error",
               message:
                 "cannot set field: the character doesn't meet the requirement " <>
                   "to set equipped on naveket"
             }

      assert [%{"equipped" => false}] = fields(@lawful)
    end

    test "add is an error, adding nothing" do
      assert add(@lawful, "naveket", %{"equipped" => true}) == %{
               status: "error",
               message:
                 "cannot add item: the character doesn't meet the requirement " <>
                   "to set equipped on naveket"
             }

      assert fields(@lawful) == []
    end

    test "activate is an error" do
      resp =
        run(%{
          "command" => "characters.activate",
          "character" => @lawful,
          "verb" => "prepare",
          "items" => ["sanctuary"]
        })

      assert resp == %{
               status: "error",
               message: "the character doesn't meet the requirement to set prepared on sanctuary"
             }
    end
  end

  test "a character who meets the requirement sets the field" do
    assert add(@neutral, "naveket").status == "ok"
    assert %{status: "ok", data: data} = set(@neutral, 0, "attuned", true)
    refute Map.has_key?(data, :refused)
    assert [%{"attuned" => true}] = fields(@neutral)
  end

  describe "a refusal whose consequence applies" do
    defp exhaustion(slug) do
      Enum.find_value(
        Characters.load_character!(slug).applied_concepts,
        &(&1.id == "exhaustion" && &1.level)
      )
    end

    defp refused(level) do
      %{
        concept_type: "equipment",
        concept_id: "naveket",
        name: "Naveket",
        field: "attuned",
        consequence: %{
          concept_type: "condition",
          concept_id: "exhaustion",
          name: "Exhaustion",
          level: level
        }
      }
    end

    test "set is ok, reports the refusal and saves the consequence" do
      assert add(@lawful, "naveket").status == "ok"

      assert %{status: "ok", data: %{refused: refused, inventory: [item]}} =
               set(@lawful, 0, "attuned", true)

      assert refused == refused(1)
      assert item.fields["attuned"] == false
      assert exhaustion(@lawful) == 1
      assert [%{"attuned" => false}] = fields(@lawful)

      assert %{status: "ok", data: %{refused: refused}} = set(@lawful, 0, "attuned", true)
      assert refused == refused(2)
      assert exhaustion(@lawful) == 2
    end

    test "add is ok, adding nothing but saving the consequence" do
      assert %{status: "ok", data: %{refused: refused, inventory: []}} =
               add(@lawful, "naveket", %{"attuned" => true})

      assert refused == refused(1)
      assert fields(@lawful) == []
      assert exhaustion(@lawful) == 1
    end

    test "one with no further effect is an error that says so, saving nothing" do
      assert add(@lawful, "naveket").status == "ok"
      character = Characters.load_character!(@lawful)

      {:ok, character} =
        Characters.apply_concept(
          RuleSystems.load_system_for!(character),
          character,
          "condition",
          "exhaustion",
          level: 6
        )

      Characters.save_character!(character, true)

      assert set(@lawful, 0, "attuned", true) == %{
               status: "error",
               message:
                 "cannot set field: the character doesn't meet the requirement " <>
                   "to set attuned on naveket; Exhaustion had no further effect"
             }

      assert Characters.load_character!(@lawful) == character
    end
  end
end
