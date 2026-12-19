defmodule ExTTRPGDev.CLI.PreparationTest do
  # `characters.spells` lists each class a multiclassed caster prepares
  # through, and `characters.activate` names the one to prepare (#222).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "preparation-cleric-wizard"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  setup do
    system = RuleSystems.load_system!("dnd_5e_srd")

    decisions = [
      %Decision{scope: nil, choice: "class", selection: "cleric"},
      %Decision{scope: nil, choice: "race", selection: "human"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    character = %{
      character
      | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14}),
        metadata: %{character.metadata | slug: @slug}
    }

    {:ok, character} = Characters.level_up(system, character, class: "wizard")
    Characters.save_character!(character, true)
    on_exit(fn -> Characters.delete_character(@slug) end)
    :ok
  end

  defp prepare(items, extra \\ %{}) do
    run(
      Map.merge(
        %{
          "command" => "characters.activate",
          "character" => @slug,
          "verb" => "prepare",
          "items" => items
        },
        extra
      )
    )
  end

  test "characters.spells lists each class the character prepares through" do
    %{status: "ok", data: %{classes: classes}} =
      run(%{"command" => "characters.spells", "character" => @slug})

    assert [
             %{class: "cleric", name: "Cleric", preparation_mode: "prepared"},
             %{class: "wizard", name: "Wizard", preparation_mode: "prepared"}
           ] = classes
  end

  test "preparing names the class when more than one prepares" do
    assert prepare(["bless"]) == %{
             status: "error",
             message: "name the class to prepare for: cleric, wizard"
           }

    assert %{status: "ok"} = prepare(["bless"], %{"class" => "cleric"})

    assert [%{concept_id: "bless", source: {"class", "cleric"}}] =
             Enum.filter(Characters.load_character!(@slug).inventory, &(&1.concept_id == "bless"))
  end

  test "naming a class the character doesn't prepare through is an error" do
    assert prepare(["bless"], %{"class" => "fighter"}) == %{
             status: "error",
             message: ~s("fighter" is not a class this character prepares through)
           }
  end
end
