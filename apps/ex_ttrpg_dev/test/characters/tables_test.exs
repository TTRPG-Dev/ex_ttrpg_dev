defmodule ExTTRPGDevTest.Characters.Tables do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDevTest.TablesFixture, as: Fixture

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  @bonds [
    "I owe my life to the priest who took me in.",
    "Everything I do is for the common people.",
    "I will protect the temple where I served.",
    "I seek to preserve a sacred text."
  ]

  describe "roll_table/2" do
    test "returns the roll and the entry it lands on", %{system: system} do
      for _ <- 1..20 do
        assert {:ok, %{roll: roll, entry: {:text, text}}} = Characters.roll_table(system, "bond")
        assert roll in 1..4
        assert text == Enum.at(@bonds, roll - 1)
      end
    end

    test "a concept entry comes back as the concept", %{system: system} do
      results =
        for _ <- 1..40 do
          {:ok, %{entry: entry}} = Characters.roll_table(system, "boon")
          entry
        end

      assert Enum.uniq(results) -- [{:concept, "feat", "lucky"}, {:text, "Nothing happens."}] ==
               []
    end

    test "an unknown table is an error", %{system: system} do
      assert Characters.roll_table(system, "trinket") == {:error, {:unknown_table, "trinket"}}
    end
  end

  describe "table_rows/2" do
    test "lists every entry with the roll that lands on it", %{system: system} do
      assert {:ok, rows} = Characters.table_rows(system, "bond")

      assert rows ==
               Enum.with_index(@bonds, 1)
               |> Enum.map(fn {t, n} -> %{roll: n, entry: {:text, t}} end)
    end

    test "an unknown table is an error", %{system: system} do
      assert Characters.table_rows(system, "trinket") == {:error, {:unknown_table, "trinket"}}
    end
  end
end
