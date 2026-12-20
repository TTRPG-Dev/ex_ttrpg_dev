defmodule ExTTRPGDev.CLI.SpellsSheetTest do
  # `characters.spells` shows each source's spell save DC and attack bonus,
  # spells from a source that isn't a class under `other_sources`, and
  # `characters.roll` reads a spell attack's bonus from a named source
  # (#222).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "spells-sheet-high-elf-wizard"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  # A high elf wizard who took a bard level, knowing light as a high elf
  # and charm_person as both a wizard and a bard.
  setup do
    system = RuleSystems.load_system!("dnd_5e_srd")

    decisions = [
      %Decision{scope: nil, choice: "class", selection: "wizard"},
      %Decision{scope: nil, choice: "race", selection: "elf"},
      %Decision{scope: {"race", "elf"}, choice: "subrace", selection: "high_elf"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    character = %{
      character
      | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14}),
        metadata: %{character.metadata | slug: @slug}
    }

    {:ok, character} = Characters.level_up(system, character, class: "bard")

    {:ok, character, []} =
      Characters.resolve_choice(system, character, {"race", "high_elf"}, "cantrip", "light")

    copies =
      for class <- ~w(wizard bard) do
        {:ok, item} = InventoryItem.new("spell", "charm_person", system.inventory_rules)
        %{item | source: {"class", class}}
      end

    Characters.save_character!(%{character | inventory: character.inventory ++ copies}, true)
    on_exit(fn -> Characters.delete_character(@slug) end)
    :ok
  end

  test "each class and each other source shows its spell save DC and attack bonus" do
    %{status: "ok", data: data} = run(%{"command" => "characters.spells", "character" => @slug})

    assert [%{class: "wizard"} = wizard, %{class: "bard"}] = data.classes
    assert is_integer(wizard.spell_save_dc) and is_integer(wizard.spell_attack_bonus)

    assert [
             %{type: "race", id: "high_elf", name: "High Elf", items: ["light"]} = high_elf
           ] = data.other_sources

    assert high_elf.spell_save_dc == high_elf.spell_attack_bonus + 8
  end

  test "a spell attack names its source, and the source to use when there are two" do
    roll = fn extra ->
      run(
        Map.merge(
          %{
            "command" => "characters.roll",
            "character" => @slug,
            "roll" => "spell_attack",
            "concept" => "charm_person"
          },
          extra
        )
      )
    end

    assert %{status: "error", message: message} = roll.(%{})
    assert message =~ "name one with source:"

    assert %{status: "ok", data: %{source: %{type: "class", id: "bard", name: "Bard"}}} =
             roll.(%{"source" => "bard"})

    assert %{status: "error", message: ~s("source" must be a concept id, got: 5)} =
             roll.(%{"source" => 5})
  end
end
