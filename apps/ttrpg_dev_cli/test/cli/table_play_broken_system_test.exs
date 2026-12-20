defmodule ExTTRPGDev.CLI.TablePlayBrokenSystemTest do
  # Table play on a local copy of dnd_5e_srd edited to be broken, as a
  # homebrew system can be (#359).
  use ExUnit.Case, async: false

  # Loading the broken copies warns about them, as it should.
  @moduletag :capture_log

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.Globals
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @system "table_play_broken"
  @slug "table-play-broken-fighter"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  defp run(command, fields),
    do: run(Map.merge(%{"command" => command, "character" => @slug}, fields))

  # Copies dnd_5e_srd to @system, replaces `from` with `to` in the given
  # concept file, and saves a first-level human fighter of it with every
  # ability at 14 (12 hit points).
  defp broken_system!(file, from, to) do
    ExUnit.CaptureLog.capture_log(fn ->
      %{status: "ok"} =
        run(%{"command" => "systems.copy", "system" => "dnd_5e_srd", "slug" => @system})
    end)

    path = Path.join([Globals.local_system_configs_path(), @system, "concepts", file])
    content = File.read!(path)
    assert content =~ from
    File.write!(path, String.replace(content, from, to))

    system = RuleSystems.load_system!(@system)

    decisions = [
      %Decision{scope: nil, choice: "class", selection: "fighter"},
      %Decision{scope: nil, choice: "race", selection: "human"},
      %Decision{scope: nil, choice: "background", selection: "acolyte"}
    ]

    character = Character.gen_character!(system, decisions)

    Characters.save_character!(
      %{
        character
        | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14}),
          metadata: %{character.metadata | slug: @slug}
      },
      true
    )
  end

  setup do
    on_exit(fn ->
      Characters.delete_character(@slug)
      RuleSystems.delete_system(@system)
    end)
  end

  test "one action whose available_when doesn't evaluate doesn't block table play" do
    # death_save's available_when gives dice, neither true nor false.
    broken_system!(
      "resource_action/death_save.toml",
      ~s|available_when = "resource('hit_points').current == 0 and not condition('stable').applied and not condition('dead').applied"|,
      ~s|available_when = "dice(1, 4)"|
    )

    assert %{status: "ok", data: data} =
             run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 5})

    assert %{available: false, error: error} = Enum.find(data.actions, &(&1.id == "death_save"))
    assert error =~ "the system's condition for death_save didn't evaluate"
    assert Characters.load_character!(@slug).resource_usage["hit_points"].used == 5

    assert %{status: "error", message: message} =
             run("characters.perform", %{"action" => "death_save"})

    assert message =~ "the system's condition for death_save didn't evaluate"
  end

  describe "a resource max that isn't a whole number" do
    setup do
      # An unrounded `/`: a first-level fighter's d10 Hit Dice max is 0.5.
      broken_system!(
        "resource/hit_dice.toml",
        ~s|max = "class('fighter').level + class('paladin').level + class('ranger').level"|,
        ~s|max = "(class('fighter').level + class('paladin').level + class('ranger').level) / 2"|
      )
    end

    test "the sheet still shows, with that max as nil" do
      assert %{status: "ok", data: sheet} =
               run(%{"command" => "characters.show", "character" => @slug})

      assert %{current: 0, max: nil} = Enum.find(sheet.resources, &(&1.id == "hit_dice_d10"))
      assert {:ok, _json} = Jason.encode(sheet)
    end

    test "other resources still change, and the broken one is refused with a message" do
      assert %{status: "ok", data: %{changes: %{resources: [hit_points]}}} =
               run("characters.resources.spend", %{"resource" => "hit_points", "amount" => 1})

      assert hit_points.max == 12

      assert %{status: "error", message: message} =
               run("characters.resources.spend", %{"resource" => "hit_dice_d10", "amount" => 1})

      assert message == "the system's max for hit_dice_d10 isn't a whole number: 0.5"
    end
  end
end
