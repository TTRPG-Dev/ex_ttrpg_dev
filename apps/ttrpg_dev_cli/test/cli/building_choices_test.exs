defmodule ExTTRPGDev.CLI.BuildingChoicesTest do
  # A saved character missing a character building choice (one its
  # system added after it was built) can still make it (#251).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.CLI.Test.TablesSystem
  alias ExTTRPGDev.RuleSystems

  @initial_state %{pending: %{}, next_id: 1}
  @slug "tables-no-background"

  defp run(cmd), do: cmd |> Server.handle_command(@initial_state) |> elem(0)

  setup do
    TablesSystem.install!()
    Characters.save_character!(TablesSystem.without_background(@slug), true)

    on_exit(fn ->
      Characters.delete_character(@slug)
      RuleSystems.delete_system(TablesSystem.slug())
    end)

    :ok
  end

  defp resolve(fields) do
    %{"command" => "characters.resolve_choice", "character" => @slug}
    |> Map.merge(fields)
    |> run()
  end

  describe "resolve_choice without a scope" do
    test "records the building choice as a root decision, shown on the sheet" do
      resp = resolve(%{"choice" => "background", "selection" => "acolyte"})

      assert resp.status == "ok"
      assert %{type_name: "Background", value: "Acolyte"} in resp.data.choices

      assert [%{scope: nil, choice: "background", selection: "acolyte"}] =
               Characters.load_character!(@slug).decisions
    end

    test "refuses a selection the builder doesn't offer" do
      resp = resolve(%{"choice" => "background", "selection" => "sage"})

      assert resp.status == "error"
      assert resp.message == ~s("sage" is not a background this character can choose)
      assert Characters.load_character!(@slug).decisions == []
    end

    test "refuses a concept type that isn't a building choice" do
      resp = resolve(%{"choice" => "feat", "selection" => "lucky"})

      assert resp.message == ~s("feat" is not a character building choice of this system)
    end

    test "refuses a building choice the character already made" do
      assert resolve(%{"choice" => "background", "selection" => "acolyte"}).status == "ok"

      resp = resolve(%{"choice" => "background", "selection" => "acolyte"})

      assert resp.message == "the character already has a background"
      assert length(Characters.load_character!(@slug).decisions) == 1
    end
  end

  describe "pending choices" do
    test "list the missing building choice, with no scope" do
      resp = run(%{"command" => "characters.choices", "character" => @slug})

      assert [%{id: "background", building_choice: true, options: [%{id: "acolyte"}]}] =
               resp.data.pending_choices
    end

    test "random resolution makes it, and the sheet shows it" do
      resp = run(%{"command" => "characters.random_resolve", "character" => @slug})

      assert %{name: "Background", selection_name: "Acolyte"} in Enum.map(
               resp.data.resolutions,
               &Map.take(&1, [:name, :selection_name])
             )

      assert %{type_name: "Background", value: "Acolyte"} in resp.data.choices

      pending = run(%{"command" => "characters.choices", "character" => @slug})
      assert pending.data.pending_choices == []
    end
  end
end
