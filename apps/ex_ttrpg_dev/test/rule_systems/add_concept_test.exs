defmodule ExTTRPGDev.RuleSystems.AddConceptTest do
  # Not async: points the global store root at a fresh directory per test.
  use ExUnit.Case
  alias ExTTRPGDev.RuleSystem.Store.FileSystem
  alias ExTTRPGDev.RuleSystems

  @schema %{
    "category" => %{"type" => "enum", "values" => ["weapon", "armor"], "required" => true},
    "weight" => %{"type" => "number", "min" => 0},
    "cost" => %{
      "type" => "table",
      "fields" => %{"amount" => %{"type" => "integer", "required" => true}}
    },
    "damage_type" => %{"type" => "concept", "concept_type" => "damage_type"}
  }

  setup do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_ac_#{System.unique_integer([:positive])}")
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
    {:ok, "damage_type"} = RuleSystems.add_concept_type("homebrew", %{"name" => "Damage Type"})

    {:ok, "equipment"} =
      RuleSystems.add_concept_type("homebrew", %{"name" => "Equipment", "fields" => @schema})

    {:ok, "slashing"} =
      RuleSystems.add_concept("homebrew", "damage_type", %{"name" => "Slashing"})

    :ok
  end

  defp source, do: elem(FileSystem.fetch("homebrew", "1.0.0"), 1)

  defp metadata(type_id, id) do
    system = RuleSystems.load_system!("homebrew")
    system.concept_metadata[{type_id, id}]
  end

  test "adds a concept with an ID derived from its name, in a file of its own" do
    assert {:ok, "longsword_1"} =
             RuleSystems.add_concept("homebrew", "equipment", %{
               "name" => " Longsword +1 ",
               "category" => "weapon",
               "weight" => 3,
               "cost" => %{"amount" => 1015},
               "damage_type" => "slashing"
             })

    assert %{"name" => "Longsword +1", "category" => "weapon", "weight" => 3} =
             metadata("equipment", "longsword_1")

    assert {"concepts/equipment/longsword_1.toml",
            %{"equipment" => %{"longsword_1" => %{"name" => "Longsword +1"}}}} =
             List.keyfind(source().concepts, "concepts/equipment/longsword_1.toml", 0)
  end

  test "leaves the system's other concept files unchanged" do
    before = source().concepts

    {:ok, _} =
      RuleSystems.add_concept("homebrew", "equipment", %{"name" => "Club", "category" => "weapon"})

    assert source().concepts -- before == [
             {"concepts/equipment/club.toml",
              %{"equipment" => %{"club" => %{"name" => "Club", "category" => "weapon"}}}}
           ]
  end

  test "adds to a hand-written file that already has the concept's path" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        file =
          {"concepts/equipment/club.toml",
           %{"damage_type" => %{"bludgeoning" => %{"name" => "Bludgeoning"}}}}

        %{source | concepts: source.concepts ++ [file]}
      end)

    {:ok, "club"} =
      RuleSystems.add_concept("homebrew", "equipment", %{"name" => "Club", "category" => "weapon"})

    assert {_, %{"damage_type" => %{"bludgeoning" => _}, "equipment" => %{"club" => _}}} =
             List.keyfind(source().concepts, "concepts/equipment/club.toml", 0)
  end

  # On a case-insensitive filesystem the two paths are one file.
  test "a hand-written file whose path differs only in case is the same file" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        file =
          {"concepts/Equipment/Axe.toml",
           %{"equipment" => %{"handaxe" => %{"name" => "Handaxe", "category" => "weapon"}}}}

        %{source | concepts: source.concepts ++ [file]}
      end)

    {:ok, "axe"} =
      RuleSystems.add_concept("homebrew", "equipment", %{"name" => "Axe", "category" => "weapon"})

    paths = Enum.map(source().concepts, &elem(&1, 0))
    refute "concepts/equipment/axe.toml" in paths

    assert {_, %{"equipment" => %{"handaxe" => _, "axe" => _}}} =
             List.keyfind(source().concepts, "concepts/Equipment/Axe.toml", 0)
  end

  test "refuses metadata the schema refuses, with the load's messages, storing nothing" do
    before = source()

    assert {:error, {:invalid_update, {:invalid_metadata, messages}}} =
             RuleSystems.add_concept("homebrew", "equipment", %{
               "name" => "Naveket",
               "weight" => -1,
               "rarty" => "rare",
               "damage_type" => "psychic"
             })

    assert Enum.any?(messages, &(&1 =~ ~s(missing required field "category")))
    assert Enum.any?(messages, &(&1 =~ ~s(unknown field "rarty")))
    assert Enum.any?(messages, &(&1 =~ "weight"))
    assert Enum.any?(messages, &(&1 =~ "psychic"))
    assert Enum.all?(messages, &(&1 =~ "equipment.naveket"))
    assert source() == before
  end

  # The same concept written by hand fails the load with the same messages.
  test "its messages are the ones a hand-written concept gets" do
    fields = %{"name" => "Naveket", "category" => "exotic", "rarty" => "rare"}

    {:error, {:invalid_update, {:invalid_metadata, added}}} =
      RuleSystems.add_concept("homebrew", "equipment", fields)

    {:error, {:invalid_update, {:invalid_metadata, by_hand}}} =
      RuleSystems.update_system("homebrew", fn source ->
        file = {"concepts/by_hand.toml", %{"equipment" => %{"naveket" => fields}}}
        %{source | concepts: source.concepts ++ [file]}
      end)

    assert Enum.sort(added) == Enum.sort(by_hand)
  end

  test "refuses mechanics, storing nothing" do
    before = source()

    for {fields, keys} <- [
          {%{"contributes" => [%{"target" => "x", "value" => 1}]}, ["contributes"]},
          {%{"choices" => %{}, "grants" => []}, ["choices", "grants"]},
          {%{"bonus" => %{"type" => "accumulator"}}, ["bonus"]},
          {%{"total" => %{"formula" => "1 + 1"}}, ["total"]},
          {%{"hidden" => %{"formula" => "1"}}, ["hidden"]},
          {%{"pc_available" => %{"type" => "accumulator"}}, ["pc_available"]}
        ] do
      fields = Map.merge(%{"name" => "Club", "category" => "weapon"}, fields)

      assert {:error, {:invalid_concept, {:not_metadata, ^keys}}} =
               RuleSystems.add_concept("homebrew", "equipment", fields)
    end

    assert source() == before
  end

  test "a declared table field with a type key is metadata, not a node" do
    {:ok, "damage"} =
      RuleSystems.add_concept_type("homebrew", %{
        "name" => "Damage",
        "fields" => %{
          "hit" => %{"type" => "table", "fields" => %{"type" => %{"type" => "string"}}}
        }
      })

    assert {:ok, "hit"} =
             RuleSystems.add_concept("homebrew", "damage", %{
               "name" => "Hit",
               "hit" => %{"type" => "slashing"}
             })
  end

  test "hidden and pc_available are set like metadata" do
    {:ok, "secret_blade"} =
      RuleSystems.add_concept("homebrew", "equipment", %{
        "name" => "Secret Blade",
        "category" => "weapon",
        "hidden" => true,
        "pc_available" => false
      })

    assert %{"hidden" => true, "pc_available" => false} = metadata("equipment", "secret_blade")
  end

  test "refuses a hidden that isn't a boolean, with the load's message" do
    assert {:error, {:invalid_update, {:invalid_metadata, [message]}}} =
             RuleSystems.add_concept("homebrew", "equipment", %{
               "name" => "Secret",
               "category" => "weapon",
               "hidden" => "true"
             })

    assert message == ~s|equipment.secret: "hidden" must be true or false, got: "true"|
  end

  test "drops nil settings at any depth, as not given" do
    {:ok, "club"} =
      RuleSystems.add_concept("homebrew", "equipment", %{
        "name" => "Club",
        "category" => "weapon",
        "weight" => nil,
        "cost" => %{"amount" => 1, "note" => nil}
      })

    meta = metadata("equipment", "club")
    refute Map.has_key?(meta, "weight")
    assert meta["cost"] == %{"amount" => 1}
  end

  test "refuses an ID the type already has, in any file" do
    :ok =
      RuleSystems.update_system("homebrew", fn source ->
        file =
          {"concepts/armory.toml",
           %{"equipment" => %{"club" => %{"name" => "Club", "category" => "weapon"}}}}

        %{source | concepts: source.concepts ++ [file]}
      end)

    assert {:error, {:concept_exists, {"equipment", "club"}}} =
             RuleSystems.add_concept("homebrew", "equipment", %{
               "name" => "CLUB",
               "category" => "weapon"
             })
  end

  test "refuses an undeclared concept type" do
    assert {:error, {:unknown_concept_type, "potion"}} =
             RuleSystems.add_concept("homebrew", "potion", %{"name" => "Healing"})
  end

  test "refuses a missing, blank or non-string name, or one no formula could use" do
    for fields <- [%{}, %{"name" => " "}, %{"name" => nil}] do
      assert {:error, {:invalid_concept, {:missing_required_key, "name"}}} =
               RuleSystems.add_concept("homebrew", "equipment", fields)
    end

    assert {:error, {:invalid_concept, {:not_a_string, "name", 5}}} =
             RuleSystems.add_concept("homebrew", "equipment", %{"name" => 5})

    assert {:error, {:invalid_concept_id, ""}} =
             RuleSystems.add_concept("homebrew", "equipment", %{"name" => "+++"})

    assert {:error, {:invalid_concept_id, "épée"}} =
             RuleSystems.add_concept("homebrew", "equipment", %{"name" => "Épée"})
  end

  test "refuses a key that isn't a string, at any depth" do
    assert {:error, {:invalid_concept, {:not_a_string_key, :amount}}} =
             RuleSystems.add_concept("homebrew", "equipment", %{
               "name" => "Club",
               "cost" => %{amount: 1}
             })
  end

  test "refuses unknown and bundled systems" do
    assert {:error, {:not_configured, "nope"}} =
             RuleSystems.add_concept("nope", "equipment", %{"name" => "Club"})

    assert {:error, {:not_modifiable, :clone_required}} =
             RuleSystems.add_concept("dnd_5e_srd", "equipment", %{"name" => "Club"})
  end

  # On a clone of the SRD. Gear, not the issue's weapon: SRD weapons need
  # node fields a form can't give them (#385).
  test "adds equipment to a clone of the SRD" do
    {:ok, "my_homebrew"} = RuleSystems.clone_system("dnd_5e_srd", "my_homebrew")

    assert {:ok, "bag_of_holding_lite"} =
             RuleSystems.add_concept("my_homebrew", "equipment", %{
               "name" => "Bag of Holding (Lite)",
               "category" => "adventuring_gear",
               "cost" => %{"amount" => 100, "currency" => "gp"},
               "weight" => 5
             })

    assert %{"category" => "adventuring_gear"} =
             RuleSystems.load_system!("my_homebrew").concept_metadata[
               {"equipment", "bag_of_holding_lite"}
             ]

    assert {:error, {:invalid_update, {:invalid_metadata, messages}}} =
             RuleSystems.add_concept("my_homebrew", "equipment", %{
               "name" => "Naveket",
               "weapon_category" => "exotic"
             })

    assert Enum.any?(messages, &(&1 =~ ~s(equipment.naveket: missing required field "category")))
    assert Enum.any?(messages, &(&1 =~ "exotic"))
  end
end
