defmodule ExTTRPGDev.RuleSystem.TableRulesTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, TableRules}
  alias ExTTRPGDevTest.TablesFixture

  # Loads the fixture with `from` replaced by `to` in its tables file, and
  # builds the graph.
  defp build_with(from, to) do
    {:ok, data} =
      TablesFixture.load_modified(fn dir ->
        TablesFixture.replace_in(dir, "concepts/tables.toml", from, to)
      end)

    Graph.build(data)
  end

  defp table_meta(id), do: TablesFixture.system!().concept_metadata[{"table", id}]

  test "the fixture's tables are valid" do
    {:ok, data} = Loader.load(TablesFixture.path())
    assert {:ok, _} = Graph.build(data)
  end

  describe "validation" do
    test "dice are required" do
      assert {:error, {:invalid_table, message}} = build_with(~s|dice = "1d4"\n|, "")
      assert message =~ "table('bond') needs dice"
    end

    test "dice must parse" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|dice = "1d4"|, ~s|dice = "a d4"|)

      assert message =~ "table('bond').dice is invalid"
    end

    test "dice can't have a multiplier, since a multiplied roll skips entries" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|dice = "1d4"|, ~s|dice = "1d4*10"|)

      assert message =~ "can't have a multiplier"
    end

    test "the dice must name exactly one entry per possible roll" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|dice = "1d4"|, ~s|dice = "1d6"|)

      assert message =~ "table('bond') rolls 1d6 (1-6), which needs 6 entries, got 4"
    end

    test "a roll range that doesn't start at 1 counts from its lowest total" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|dice = "1d4"|, ~s|dice = "2d4"|)

      assert message =~ "rolls 2d4 (2-8), which needs 7 entries"
    end

    test "entries must be a non-empty list" do
      assert {:error, {:invalid_table, message}} =
               build_with(
                 ~s|entries = [{type = "feat", id = "lucky"}, "Nothing happens."]|,
                 "entries = []"
               )

      assert message =~ "table('boon').entries must be a non-empty list"
    end

    test "a text entry can't be blank" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|"Nothing happens."|, ~s|"  "|)

      assert message =~ "table('boon').entries[2] is blank"
    end

    test "a concept entry must name a defined concept" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|id = "lucky"|, ~s|id = "unlucky"|)

      assert message =~ "table('boon').entries[1] names feat('unlucky'), which isn't defined"
    end

    test "a concept entry has only a type and an id" do
      assert {:error, {:invalid_table, message}} =
               build_with(~s|id = "lucky"}|, ~s|id = "lucky", weight = 2}|)

      assert message =~ "must be text or {type"
    end

    test "an entry that is neither text nor a concept is rejected" do
      assert {:error, {:invalid_table, _}} = build_with(~s|"Nothing happens."|, "3")
    end

    test "one ID can't name two concept types in a table" do
      {:ok, data} =
        TablesFixture.load_modified(fn dir ->
          TablesFixture.replace_in(
            dir,
            "concepts/tables.toml",
            ~s|dice = "1d2"\nentries = [{type = "feat", id = "lucky"}, "Nothing happens."]|,
            ~s|dice = "1d2"\nentries = [{type = "feat", id = "lucky"}, {type = "ability", id = "lucky"}]|
          )

          File.write!(
            Path.join(dir, "concepts/core.toml"),
            "\n[ability.lucky]\nname = \"Luck\"\n",
            [:append]
          )
        end)

      assert {:error, {:invalid_table, message}} = Graph.build(data)
      assert message =~ ~s|name "lucky" as more than one type|
    end
  end

  describe "a choice answered from a table" do
    defp build_backgrounds_with(from, to) do
      {:ok, data} =
        TablesFixture.load_modified(fn dir ->
          TablesFixture.replace_in(dir, "concepts/backgrounds.toml", from, to)
        end)

      Graph.build(data)
    end

    test "must name its table" do
      assert {:error, {:invalid_table_choice, message}} =
               build_backgrounds_with(~s|table = "bond"\n|, "")

      assert message =~ "background('acolyte').choices.bond needs the table to roll on"
    end

    test "must name a defined table" do
      assert {:error, {:invalid_table_choice, message}} =
               build_backgrounds_with(~s|table = "bond"|, ~s|table = "flaw"|)

      assert message =~ ~s|names table "flaw", which isn't defined|
    end

    for key <- ~w(options grants_to contributes_field contributes_value) do
      @key key

      test "can't have #{@key}" do
        assert {:error, {:invalid_table_choice, message}} =
                 build_backgrounds_with(~s|table = "boon"|, ~s|table = "boon"\n#{@key} = "x"|)

        assert message =~ "rolls on a table, so it can't have #{inspect(@key)}"
      end
    end

    # Storied's own choice rolls on boon instead of bond.
    defp build_storied_rolling_boon(edit) do
      {:ok, data} =
        TablesFixture.load_modified(fn dir ->
          TablesFixture.replace_in(
            dir,
            "concepts/core.toml",
            ~s|table = "bond"|,
            ~s|table = "boon"|
          )

          edit.(dir)
        end)

      Graph.build(data)
    end

    test "can't roll on a table that grants its own concept" do
      assert {:error, {:invalid_table_choice, message}} =
               build_storied_rolling_boon(fn dir ->
                 TablesFixture.replace_in(
                   dir,
                   "concepts/tables.toml",
                   ~s|id = "lucky"|,
                   ~s|id = "storied"|
                 )
               end)

      assert message =~
               ~s|feat('storied').choices.bond rolls on table "boon", whose entry | <>
                 "feat('storied') leads back to feat('storied')"
    end

    test "can't roll on a table whose entry leads back through other choices" do
      assert {:error, {:invalid_table_choice, message}} =
               build_storied_rolling_boon(fn dir ->
                 File.write!(
                   Path.join(dir, "concepts/core.toml"),
                   ~s|\n[feat.lucky.choices.next]\ntype = "feat"\noptions = ["storied"]\n|,
                   [:append]
                 )
               end)

      assert message =~ "whose entry feat('lucky') leads back to feat('storied')"
    end

    test "may roll on a table whose entries lead elsewhere" do
      assert {:ok, _} = build_storied_rolling_boon(fn _dir -> :ok end)
    end

    test "allow_custom_text must be a boolean" do
      assert {:error, {:invalid_table_choice, message}} =
               build_backgrounds_with("allow_custom_text = true", ~s|allow_custom_text = "yes"|)

      assert message =~ "allow_custom_text must be true or false"
    end
  end

  test "entries on a concept that isn't a table are warned about" do
    log =
      capture_log(fn ->
        {:ok, _} =
          TablesFixture.load_modified(fn dir ->
            File.write!(
              Path.join(dir, "concepts/core.toml"),
              "\n[feat.odd]\nname = \"Odd\"\nentries = [\"a\"]\n",
              [:append]
            )
          end)
      end)

    assert log =~ ~s|"entries" on "feat" concept(s)|
  end

  describe "rows/1" do
    test "pairs each entry with the roll that lands on it" do
      assert [
               %{roll: 1, entry: {:concept, "feat", "lucky"}},
               %{roll: 2, entry: {:text, "Nothing happens."}}
             ] = TableRules.rows(table_meta("boon"))
    end

    test "starts at the dice's lowest total" do
      meta = %{"dice" => "2d2", "entries" => ["two", "three", "four"]}
      assert Enum.map(TableRules.rows(meta), & &1.roll) == [2, 3, 4]
    end
  end

  test "entry_for_roll/2 finds the entry a roll lands on" do
    assert TableRules.entry_for_roll(table_meta("bond"), 2) ==
             {:text, "Everything I do is for the common people."}

    assert TableRules.entry_for_roll(table_meta("bond"), 5) == nil
  end

  test "concept_entry_type/2 finds a concept entry's type by its ID" do
    assert TableRules.concept_entry_type(table_meta("boon"), "lucky") == "feat"
    assert TableRules.concept_entry_type(table_meta("boon"), "unknown") == nil
  end
end
