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

  test "a concept missing from the metadata counts as available" do
    assert PcAvailability.available?(%{}, "race", "unknown")
  end
end
