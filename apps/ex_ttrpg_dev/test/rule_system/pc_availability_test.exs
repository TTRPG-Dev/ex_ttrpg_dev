defmodule ExTTRPGDev.RuleSystem.PcAvailabilityTest do
  # Not async: a test here asserts a captured log is empty, and
  # capture_log records every process's log lines (as in loader_test.exs).
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, PcAvailability}
  alias ExTTRPGDevTest.PcAvailableFixture

  doctest PcAvailability

  test "the fixture is valid and loads without warnings" do
    log =
      capture_log(fn ->
        {:ok, data} = Loader.load(PcAvailableFixture.path())
        assert {:ok, _} = Graph.build(data)
      end)

    assert log == ""
  end

  test "pc_available must be a boolean" do
    {:ok, data} =
      PcAvailableFixture.load_modified(fn dir ->
        PcAvailableFixture.replace_in(
          dir,
          "concepts/races.toml",
          "[race.kobold]\nname = \"Kobold\"\npc_available = false",
          "[race.kobold]\nname = \"Kobold\"\npc_available = \"no\""
        )
      end)

    assert {:error, {:invalid_pc_available, message}} = Graph.build(data)
    assert message == ~s|race('kobold').pc_available must be true or false, got: "no"|
  end

  # Loads the fixture with `modify` applied to its races file, and builds
  # the graph.
  defp build_races(modify) do
    {:ok, data} =
      PcAvailableFixture.load_modified(fn dir ->
        file = Path.join(dir, "concepts/races.toml")
        File.write!(file, modify.(File.read!(file)))
      end)

    Graph.build(data)
  end

  defp hide(races, name),
    do:
      String.replace(races, ~s|name = "#{name}"\n|, ~s|name = "#{name}"\npc_available = false\n|)

  describe "building must have something to offer" do
    test "a building choice whose roots are all hidden fails the load" do
      assert {:error, {:invalid_pc_available, message}} =
               build_races(&(&1 |> hide("Human") |> hide("Elf")))

      assert message ==
               "every race a character can start with sets pc_available = false " <>
                 "(elf, human, kobold), so building has none to offer"
    end

    test "a choice on an offered concept whose options are all hidden fails the load" do
      assert {:error, {:invalid_pc_available, message}} =
               build_races(&String.replace(&1, ~s|["high_elf", "drow"]|, ~s|["drow"]|))

      assert message ==
               "race('elf').choices.subrace: every option sets pc_available = false " <>
                 "(drow), so the choice can't be answered"
    end

    test "a hidden concept's choice may offer only hidden options" do
      assert {:ok, _} =
               build_races(
                 &(&1 <> ~s|\n[race.kobold.choices.subrace]\ntype = "race"\noptions = ["drow"]\n|)
               )
    end

    test "a creature's choice may offer only hidden options" do
      {:ok, data} =
        PcAvailableFixture.load_modified(fn dir ->
          File.write!(
            Path.join(dir, "concepts/creatures.toml"),
            ~s|\n[creature.kobold_scout.choices.kin]\ntype = "race"\noptions = ["kobold"]\n|,
            [:append]
          )
        end)

      assert {:ok, _} = Graph.build(data)
    end
  end

  test "a concept missing from the metadata counts as available" do
    assert PcAvailability.available?(%{}, "race", "unknown")
  end
end
