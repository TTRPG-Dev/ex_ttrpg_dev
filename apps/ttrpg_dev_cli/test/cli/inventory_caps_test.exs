defmodule ExTTRPGDev.CLI.InventoryCapsTest do
  # `characters.inventory.add` and `.set` hold items to their type's
  # activation caps (#218).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.CLI.Test.AttunementSystem
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "attunement-sage"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  setup do
    AttunementSystem.install!()
    Characters.save_character!(AttunementSystem.sage(@slug), true)

    on_exit(fn ->
      Characters.delete_character(@slug)
      RuleSystems.delete_system(AttunementSystem.slug())
    end)

    :ok
  end

  defp add(id, fields) do
    run(%{
      "command" => "characters.inventory.add",
      "character" => @slug,
      "type" => "equipment",
      "id" => id,
      "fields" => fields
    })
  end

  defp set(index, value) do
    run(%{
      "command" => "characters.inventory.set",
      "character" => @slug,
      "index" => index,
      "field" => "attuned",
      "value" => value
    })
  end

  defp attuned, do: Enum.map(Characters.load_character!(@slug).inventory, & &1.fields["attuned"])

  @cap_message "cannot set field: attuned is capped at 1, already reached; unset it on another item first"

  test "set refuses a field past its cap, and saves nothing" do
    assert add("shield", %{"attuned" => true}).status == "ok"
    assert add("cloak_of_protection", %{}).status == "ok"

    resp = set(1, true)
    assert resp.status == "error"
    assert resp.message == @cap_message
    assert attuned() == [true, false]

    assert set(0, false).status == "ok"
    assert set(1, true).status == "ok"
    assert attuned() == [false, true]
  end

  test "add refuses an item set past the cap" do
    assert add("shield", %{"attuned" => true}).status == "ok"

    resp = add("cloak_of_protection", %{"attuned" => true})
    assert resp.status == "error"

    assert resp.message ==
             "cannot add item: attuned is capped at 1, already reached; " <>
               "unset it on another item first"

    assert attuned() == [true]
  end

  test "set at an index without an item is an error, not a crash" do
    resp = set(0, true)
    assert resp.status == "error"
    assert resp.message == "cannot set field: no inventory item at index 0"
  end
end
