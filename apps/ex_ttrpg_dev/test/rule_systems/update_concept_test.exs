defmodule ExTTRPGDev.RuleSystems.UpdateConceptTest do
  # Not async: points the global store root at a fresh directory per test.
  use ExUnit.Case
  alias ExTTRPGDev.RuleSystem.Store.FileSystem
  alias ExTTRPGDev.RuleSystems

  @schema %{
    "category" => %{"type" => "enum", "values" => ["weapon", "armor"], "required" => true},
    "weight" => %{"type" => "number", "min" => 0},
    "description" => %{"type" => "string"}
  }

  # A hand-written concept with mechanics, in a file with another concept.
  @armory {"concepts/armory.toml",
           %{
             "equipment" => %{
               "club" => %{
                 "name" => "Club",
                 "category" => "weapon",
                 "weight" => 2,
                 "description" => "A stick.",
                 "bonus" => %{"type" => "accumulator", "base" => "1"},
                 "contributes" => [%{"target" => "equipment('club').bonus", "value" => 1}]
               },
               "shield" => %{"name" => "Shield", "category" => "armor"}
             }
           }}

  setup do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_uc_#{System.unique_integer([:positive])}")
    previous = Application.fetch_env!(:ex_ttrpg_dev, :local_system_configs_path)

    Application.put_env(
      :ex_ttrpg_dev,
      :local_system_configs_path,
      Path.join(dir, "local_system_configs")
    )

    on_exit(fn ->
      Application.put_env(:ex_ttrpg_dev, :local_system_configs_path, previous)
      File.rm_rf!(dir)
    end)

    {:ok, "homebrew"} = RuleSystems.create_system(%{"name" => "Homebrew"})

    {:ok, "equipment"} =
      RuleSystems.add_concept_type("homebrew", %{"name" => "Equipment", "fields" => @schema})

    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        %{source | concepts: source.concepts ++ [@armory]}
      end)

    :ok
  end

  defp source, do: elem(FileSystem.fetch("homebrew", "1.0.0"), 1)
  defp armory, do: source().concepts |> List.keyfind("concepts/armory.toml", 0) |> elem(1)
  defp club, do: armory()["equipment"]["club"]

  test "merges the given fields and keeps the rest, mechanics included" do
    assert {:ok, "club"} =
             RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{
               "weight" => 3,
               "name" => " Great Club "
             })

    {_, original} = @armory
    expected = %{original["equipment"]["club"] | "weight" => 3, "name" => "Great Club"}
    assert club() == expected
    assert armory()["equipment"]["shield"] == original["equipment"]["shield"]

    system = RuleSystems.load_system!("homebrew")

    assert %{"weight" => 3, "name" => "Great Club"} =
             system.concept_metadata[{"equipment", "club"}]

    assert Map.has_key?(system.nodes, {"equipment", "club", "bonus"})
  end

  test "leaves other concept files unchanged" do
    {:ok, _} =
      RuleSystems.add_concept("homebrew", "equipment", %{"name" => "Axe", "category" => "weapon"})

    before = List.keydelete(source().concepts, "concepts/armory.toml", 0)

    {:ok, "club"} =
      RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{"weight" => 3})

    assert List.keydelete(source().concepts, "concepts/armory.toml", 0) == before
  end

  test "updates a concept add_concept/3 wrote" do
    {:ok, "axe"} =
      RuleSystems.add_concept("homebrew", "equipment", %{"name" => "Axe", "category" => "weapon"})

    {:ok, "axe"} = RuleSystems.update_concept("homebrew", {"equipment", "axe"}, %{"weight" => 4})

    assert {_, %{"equipment" => %{"axe" => %{"weight" => 4, "category" => "weapon"}}}} =
             List.keyfind(source().concepts, "concepts/equipment/axe.toml", 0)
  end

  test "clear removes fields" do
    {:ok, "club"} =
      RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{},
        clear: ["description", "weight"]
      )

    refute Map.has_key?(club(), "description")
    refute Map.has_key?(club(), "weight")
    assert club()["category"] == "weapon"
  end

  # A form sends a table field whole; merging into it would leave no way
  # to remove one of its keys.
  test "a given table replaces the whole field, without its nils" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        schemas =
          put_in(source.schemas, ["equipment", "fields", "cost"], %{
            "type" => "table",
            "fields" => %{"amount" => %{"type" => "integer"}, "note" => %{"type" => "string"}}
          })

        concepts =
          List.keyreplace(source.concepts, "concepts/armory.toml", 0, {
            "concepts/armory.toml",
            put_in(elem(@armory, 1), ["equipment", "club", "cost"], %{
              "amount" => 1,
              "note" => "each"
            })
          })

        %{source | schemas: schemas, concepts: concepts}
      end)

    {:ok, "club"} =
      RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{
        "cost" => %{"amount" => 2, "note" => nil}
      })

    assert club()["cost"] == %{"amount" => 2}
  end

  test "a nil setting changes nothing" do
    {:ok, "club"} =
      RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{"weight" => nil})

    assert club()["weight"] == 2
  end

  test "refuses metadata the schema refuses, with the load's messages, storing nothing" do
    before = source()

    assert {:error, {:invalid_update, {:invalid_metadata, messages}}} =
             RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{
               "weight" => -1,
               "rarty" => "rare"
             })

    assert Enum.any?(messages, &(&1 =~ ~s(equipment.club: unknown field "rarty")))
    assert Enum.any?(messages, &(&1 =~ "weight"))
    assert source() == before
  end

  test "clearing a required field is refused by the load, storing nothing" do
    before = source()

    assert {:error, {:invalid_update, {:invalid_metadata, [message]}}} =
             RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{},
               clear: ["category"]
             )

    assert message =~ ~s(equipment.club: missing required field "category")
    assert source() == before
  end

  test "refuses mechanics, given or cleared, storing nothing" do
    before = source()

    for {fields, clear, keys} <- [
          {%{"bonus" => 5}, [], ["bonus"]},
          {%{"contributes" => []}, [], ["contributes"]},
          {%{}, ["bonus"], ["bonus"]},
          {%{}, ["contributes"], ["contributes"]},
          {%{"total" => %{"formula" => "1"}}, [], ["total"]}
        ] do
      assert {:error, {:invalid_concept, {:not_metadata, ^keys}}} =
               RuleSystems.update_concept("homebrew", {"equipment", "club"}, fields, clear: clear)
    end

    assert source() == before
  end

  test "a hand-written node under a form key is mechanics too" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        file =
          {"concepts/odd.toml",
           %{
             "equipment" => %{
               "odd" => %{
                 "name" => "Odd",
                 "category" => "weapon",
                 "hidden" => %{"type" => "accumulator", "base" => "0"}
               }
             }
           }}

        %{source | concepts: source.concepts ++ [file]}
      end)

    for {fields, clear} <- [{%{"hidden" => true}, []}, {%{}, ["hidden"]}] do
      assert {:error, {:invalid_concept, {:not_metadata, ["hidden"]}}} =
               RuleSystems.update_concept("homebrew", {"equipment", "odd"}, fields, clear: clear)
    end
  end

  test "refuses a bad clear list" do
    for {clear, reason} <- [
          {["name"], {:cannot_clear, "name"}},
          {["weight", "description"], {:cleared_and_set, ["description", "weight"]}},
          {[:weight], {:not_a_string_key, :weight}},
          {"weight", {:not_a_list, :clear, "weight"}}
        ] do
      assert {:error, {:invalid_concept, ^reason}} =
               RuleSystems.update_concept(
                 "homebrew",
                 {"equipment", "club"},
                 %{"weight" => 1, "description" => "x"},
                 clear: clear
               )
    end
  end

  test "refuses a blank or non-string name" do
    assert {:error, {:invalid_concept, {:missing_required_key, "name"}}} =
             RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{"name" => " "})

    assert {:error, {:invalid_concept, {:not_a_string, "name", 5}}} =
             RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{"name" => 5})
  end

  test "refuses a concept or type that doesn't exist" do
    assert {:error, {:unknown_concept, {"equipment", "axe"}}} =
             RuleSystems.update_concept("homebrew", {"equipment", "axe"}, %{"weight" => 1})

    assert {:error, {:unknown_concept_type, "potion"}} =
             RuleSystems.update_concept("homebrew", {"potion", "club"}, %{"weight" => 1})
  end

  test "refuses unknown and bundled systems" do
    assert {:error, {:not_configured, "nope"}} =
             RuleSystems.update_concept("nope", {"equipment", "club"}, %{})

    assert {:error, {:not_modifiable, :clone_required}} =
             RuleSystems.update_concept("dnd_5e_srd", {"equipment", "abacus"}, %{"weight" => 3})
  end

  # A concept defined twice loads with the last file's metadata.
  test "changes the last definition of a concept defined in more than one file" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        later =
          {"concepts/zz_more.toml",
           %{"equipment" => %{"club" => %{"name" => "Club", "category" => "weapon"}}}}

        %{source | concepts: source.concepts ++ [later]}
      end)

    {:ok, "club"} =
      RuleSystems.update_concept("homebrew", {"equipment", "club"}, %{"weight" => 9})

    assert {_, %{"equipment" => %{"club" => %{"weight" => 9}}}} =
             List.keyfind(source().concepts, "concepts/zz_more.toml", 0)

    assert club()["weight"] == 2

    assert RuleSystems.load_system!("homebrew").concept_metadata[{"equipment", "club"}]["weight"] ==
             9
  end
end
