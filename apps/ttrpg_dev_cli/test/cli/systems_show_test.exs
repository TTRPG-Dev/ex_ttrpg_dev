defmodule ExTTRPGDev.CLI.SystemsShowTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.CLI.Server

  doctest ExTTRPGDev.CLI.FieldSchema

  @initial_state %{pending: %{}, next_id: 1}

  defp show(args) do
    cmd = Map.merge(%{"command" => "systems.show", "system" => "dnd_5e_srd"}, args)
    elem(Server.handle_command(cmd, @initial_state), 0)
  end

  describe "a concept type" do
    test "replies with its concepts, schema and level field" do
      data = show(%{"concept_type" => "spell"}).data

      assert %{concept_type: "spell", name: "Spell", level_field: "spell_level"} = data
      assert Enum.any?(data.concepts, &(&1 == %{id: "fireball", name: "Fireball"}))

      assert data.fields["spell_level"] ==
               %{type: "integer", required: true, min: 0, max: 9, label: "Spell Level"}

      assert %{type: "enum", required: true, values: ["abjuration" | _]} = data.fields["school"]

      assert data.fields["classes"] == %{
               type: "list",
               required: true,
               label: "Classes",
               of: %{type: "concept", required: false, concept_type: "class"}
             }
    end

    test "a table field's keys are fields" do
      fields = show(%{"concept_type" => "equipment"}).data.fields

      assert Enum.any?(fields, fn {_name, field} ->
               field.type == "table" and is_map(field.fields) and field.fields != %{}
             end)
    end

    test "a type without a schema or level field has neither" do
      data = show(%{"concept_type" => "character_progression"}).data
      assert data.level_field == nil
      assert data.fields == %{}
    end

    test "is encoded as JSON" do
      assert {:ok, _} = Jason.encode(show(%{"concept_type" => "equipment"}).data)
    end
  end

  describe "a concept type the system doesn't declare" do
    test "is refused, with or without a concept" do
      for args <- [
            %{"concept_type" => "potion"},
            %{"concept_type" => "potion", "concept_id" => "healing"}
          ] do
        assert %{status: "error", message: message} = show(args)
        assert message == ~s|rule system "dnd_5e_srd" has no concept type "potion"|
      end
    end

    test "is refused when it isn't a string" do
      assert %{status: "error", message: message} = show(%{"concept_type" => 3})
      assert message == ~s|rule system "dnd_5e_srd" has no concept type 3|
    end
  end
end
