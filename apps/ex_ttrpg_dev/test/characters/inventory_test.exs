defmodule ExTTRPGDev.Characters.InventoryTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, Effects, InventoryItem, Metadata}
  alias ExTTRPGDev.RuleSystem.{InventoryRules, Loader}
  alias ExTTRPGDevTest.ClassLevelsFixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  # test/fixtures/attunement: equipment's `attuned` is capped at
  # max(1, Wisdom modifier).
  @path Path.expand("../fixtures/attunement", __DIR__)

  setup_all do
    %{system: ClassLevelsFixture.build_system!(Loader.load!(@path))}
  end

  # A sage with the given Wisdom score, carrying `items` ({id, fields}).
  defp character(system, wisdom, items \\ []) do
    inventory =
      Enum.map(items, fn {id, fields} ->
        {:ok, item} = InventoryItem.new("equipment", id, system.inventory_rules, fields)
        item
      end)

    %Character{
      name: "Test",
      generated_values: %{{"ability", "wisdom", "score"} => wisdom},
      decisions: [%Decision{scope: nil, choice: "background", selection: "sage"}],
      inventory: inventory,
      metadata: %Metadata{
        slug: "test",
        rule_system: "attunement_test",
        rule_system_version: "0.0.1"
      }
    }
  end

  defp attuned(character),
    do: Enum.map(character.inventory, & &1.fields["attuned"])

  describe "set_item_field/5" do
    test "sets a capped field while there's room", %{system: system} do
      # Wisdom 14: two slots
      character = character(system, 14, [{"shield", %{}}, {"cloak_of_protection", %{}}])

      {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", true)
      {:ok, character} = Characters.set_item_field(system, character, 1, "attuned", true)
      assert attuned(character) == [true, true]
    end

    test "refuses to set it past the cap, naming field and cap", %{system: system} do
      character =
        character(system, 10, [{"shield", %{"attuned" => true}}, {"cloak_of_protection", %{}}])

      assert Characters.set_item_field(system, character, 1, "attuned", true) ==
               {:error, {:cap_reached, "attuned", 1}}
    end

    test "evaluates the cap against the character", %{system: system} do
      items = [{"shield", %{"attuned" => true}}, {"cloak_of_protection", %{}}]

      assert {:error, {:cap_reached, "attuned", 1}} =
               Characters.set_item_field(system, character(system, 10, items), 1, "attuned", true)

      assert {:ok, _} =
               Characters.set_item_field(system, character(system, 14, items), 1, "attuned", true)
    end

    test "only counts items of the same type", %{system: system} do
      character = character(system, 10, [{"cloak_of_protection", %{}}])

      {:ok, spell} = InventoryItem.new("spell", "light", spell_rules(), %{"attuned" => true})
      character = %{character | inventory: [spell | character.inventory]}
      system = %{system | inventory_rules: merge_rules(system.inventory_rules, spell_rules())}

      assert {:ok, _} = Characters.set_item_field(system, character, 1, "attuned", true)
    end

    test "always unsets, and re-sets an item already set, even over the cap", %{system: system} do
      # Two attuned with one slot: the cap dropped after they were set.
      character =
        character(system, 10, [
          {"shield", %{"attuned" => true}},
          {"cloak_of_protection", %{"attuned" => true}}
        ])

      assert {:ok, same} = Characters.set_item_field(system, character, 0, "attuned", true)
      assert attuned(same) == [true, true]

      assert {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", false)
      assert attuned(character) == [false, true]

      assert {:error, {:cap_reached, "attuned", 1}} =
               Characters.set_item_field(system, character, 0, "attuned", true)
    end

    test "leaves uncapped fields alone", %{system: system} do
      character =
        character(system, 10, [
          {"shield", %{"equipped" => true}},
          {"cloak_of_protection", %{"equipped" => true}}
        ])

      assert {:ok, character} = Characters.set_item_field(system, character, 0, "equipped", true)
      assert Enum.all?(character.inventory, & &1.fields["equipped"])
    end

    test "refuses an index without an item", %{system: system} do
      character = character(system, 10, [{"shield", %{}}])

      for index <- [1, -1, "0"] do
        assert Characters.set_item_field(system, character, index, "attuned", true) ==
                 {:error, {:no_inventory_item, index}}
      end
    end

    test "returns the item's field errors", %{system: system} do
      character = character(system, 10, [{"shield", %{}}])

      assert {:error, {:unknown_field, "cursed"}} =
               Characters.set_item_field(system, character, 0, "cursed", true)

      assert {:error, {:invalid_type, :boolean}} =
               Characters.set_item_field(system, character, 0, "attuned", 1)
    end

    test "returns an error, not a raise, for a character that can't be evaluated",
         %{system: system} do
      # Saved before the system rolled Wisdom.
      character = %{character(system, 10, [{"shield", %{}}]) | generated_values: %{}}

      assert Characters.set_item_field(system, character, 0, "attuned", true) ==
               {:error,
                {:evaluation_failed, {:missing_generated_value, {"ability", "wisdom", "score"}}}}
    end

    test "refuses a cap that isn't a whole number", %{system: system} do
      system = with_cap(system, "1.5")
      character = character(system, 10, [{"shield", %{}}])

      assert {:error, {:invalid_cap, "attuned", 1.5}} =
               Characters.set_item_field(system, character, 0, "attuned", true)
    end
  end

  describe "add_item/5" do
    test "adds an item with its fields at the end", %{system: system} do
      character = character(system, 10, [{"shield", %{}}])

      assert {:ok, character} =
               Characters.add_item(system, character, "equipment", "cloak_of_protection", %{
                 "attuned" => true
               })

      assert [%{concept_id: "shield"}, %{concept_id: "cloak_of_protection"}] =
               character.inventory

      assert attuned(character) == [false, true]
    end

    test "defaults to no fields over the type's defaults", %{system: system} do
      character = character(system, 10)
      assert {:ok, character} = Characters.add_item(system, character, "equipment", "shield")
      assert [%{fields: %{"attuned" => false, "equipped" => false}}] = character.inventory
    end

    test "refuses an item with a capped field set past the cap", %{system: system} do
      character = character(system, 10, [{"shield", %{"attuned" => true}}])

      assert Characters.add_item(system, character, "equipment", "cloak_of_protection", %{
               "attuned" => true
             }) == {:error, {:cap_reached, "attuned", 1}}

      assert {:ok, _} = Characters.add_item(system, character, "equipment", "cloak_of_protection")
    end

    test "returns the item's errors", %{system: system} do
      character = character(system, 10)

      assert {:error, {:not_inventoriable, "background"}} =
               Characters.add_item(system, character, "background", "sage")
    end
  end

  describe "requires_field" do
    defp armor_class(system, character) do
      {_effects, resolved} = Characters.resolved_state!(system, character)
      resolved[{"character_trait", "armor_class", "value"}]
    end

    defp save_modifiers(system, character) do
      system
      |> Characters.roll!(character, "saving_throw", "wisdom")
      |> Map.fetch!(:modifiers)
      |> Enum.map(& &1.kind)
    end

    test "an item's contributions apply only while the field is true", %{system: system} do
      character = character(system, 10, [{"cloak_of_protection", %{}}])
      assert armor_class(system, character) == 10

      {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", true)
      assert armor_class(system, character) == 11
    end

    test "and so do its roll modifiers", %{system: system} do
      character = character(system, 10, [{"cloak_of_protection", %{}}])
      assert save_modifiers(system, character) == []

      {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", true)
      assert save_modifiers(system, character) == ["minimum_die"]
    end

    test "an item without one applies as before", %{system: system} do
      character = character(system, 10, [{"shield", %{"equipped" => true}}])
      assert armor_class(system, character) == 12
    end
  end

  describe "kept resources" do
    defp hit_points_and_luck(system, character) do
      resources = resources!(system, character)
      {resources["hit_points"], resources["luck"].current}
    end

    test "an item change records the clamp, and runs on_depleted at 0", %{system: system} do
      character = character(system, 10, [{"amulet_of_vitality", %{"attuned" => true}}])
      assert {%{current: 10, max: 10}, 1} = hit_points_and_luck(system, character)

      {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", false)
      assert {%{current: 0, max: 0}, 0} = hit_points_and_luck(system, character)

      # Kept at 0 when the max comes back, rather than refilling.
      {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", true)
      assert {%{current: 0, max: 10}, 0} = hit_points_and_luck(system, character)
    end

    test "a character that can't be evaluated gets an error, not a raise", %{system: system} do
      # Saved before the system rolled Wisdom; `equipped` has no cap, so
      # only the clamp evaluates it.
      character = %{character(system, 10, [{"shield", %{}}]) | generated_values: %{}}

      assert Characters.set_item_field(system, character, 0, "equipped", true) ==
               {:error,
                {:evaluation_failed, {:missing_generated_value, {"ability", "wisdom", "score"}}}}
    end

    test "a change that makes the character evaluable again goes through", %{system: system} do
      # The shield's bonus can't be evaluated (a value no load would
      # accept), so the equipped shield breaks the character; unequipping
      # it is how the player fixes that.
      effects =
        Enum.map(system.effects, fn
          %{source: {"equipment", "shield"}} = effect -> %{effect | value: "item.charges"}
          effect -> effect
        end)

      system = %{system | effects: effects}
      character = character(system, 10, [{"shield", %{"equipped" => true}}])
      assert {:error, {:evaluation_failed, _}} = Effects.resolved_nodes(system, character)

      assert {:ok, character} = Characters.set_item_field(system, character, 0, "equipped", false)
      assert {%{current: 0, max: 0}, 1} = hit_points_and_luck(system, character)
    end

    test "adding an item records it too", %{system: system} do
      character = character(system, 10)

      {:ok, character} =
        Characters.add_item(system, character, "equipment", "amulet_of_vitality", %{
          "attuned" => true
        })

      assert {%{current: 0, max: 10}, 1} = hit_points_and_luck(system, character)
    end
  end

  describe "an item saved before its type gained a field" do
    # Saved with only the fields it had then; the schema now defaults
    # both fields to true.
    defp defaults_true(system) do
      system
      |> put_in(
        [
          Access.key(:inventory_rules),
          Access.key(:types),
          "equipment",
          Access.key(:schema),
          "attuned",
          Access.key(:default)
        ],
        true
      )
      |> put_in(
        [
          Access.key(:inventory_rules),
          Access.key(:types),
          "equipment",
          Access.key(:schema),
          "equipped",
          Access.key(:default)
        ],
        true
      )
    end

    defp saved(id), do: %InventoryItem{concept_type: "equipment", concept_id: id, fields: %{}}

    test "reads the default for requires_field and item.<field>", %{system: system} do
      system = defaults_true(system)

      character = %{character(system, 10) | inventory: [saved("cloak_of_protection")]}
      assert armor_class(system, character) == 11
      assert save_modifiers(system, character) == ["minimum_die"]

      character = %{character(system, 10) | inventory: [saved("shield")]}
      assert armor_class(system, character) == 12
    end

    test "counts the default against a cap", %{system: system} do
      system = defaults_true(system)

      character = %{
        character(system, 10)
        | inventory: [saved("shield"), saved("cloak_of_protection")]
      }

      {:ok, character} = Characters.set_item_field(system, character, 1, "attuned", false)

      assert Characters.set_item_field(system, character, 1, "attuned", true) ==
               {:error, {:cap_reached, "attuned", 1}}
    end
  end

  defp with_cap(system, cap),
    do: put_in(system.inventory_rules.types["equipment"].schema["attuned"].max_active, cap)

  defp spell_rules do
    {:ok, rules} =
      InventoryRules.from_map(%{
        "inventory_type" => %{
          "spell" => %{
            "schema" => %{"attuned" => %{"type" => "boolean", "default" => false}}
          }
        }
      })

    rules
  end

  defp merge_rules(a, b), do: %{a | types: Map.merge(a.types, b.types)}
end
