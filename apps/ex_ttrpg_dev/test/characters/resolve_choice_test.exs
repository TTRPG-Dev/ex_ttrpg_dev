defmodule ExTTRPGDevTest.Characters.ResolveChoice do
  # Characters.resolve_choice/5: answering a sub-choice, or a missing
  # character building choice, on a character that's already been made
  # (#335).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDev.RuleSystem.InventoryRules
  alias ExTTRPGDevTest.{ClassLevelsFixture, GrantsFixture, TablesFixture}

  describe "a sub-choice" do
    # The class levels fixture, with equipment kept in the inventory.
    setup do
      {:ok, rules} =
        InventoryRules.from_map(%{
          "inventory_type" => %{
            "equipment" => %{
              "activation_field" => "equipped",
              "schema" => %{"equipped" => %{"type" => "boolean", "default" => false}}
            }
          }
        })

      %{system: %{ClassLevelsFixture.system!() | inventory_rules: rules}}
    end

    test "adds the decision, and the item a grants_to inventory choice grants", %{
      system: system
    } do
      fighter = ClassLevelsFixture.character("fighter")

      assert {:ok, character, []} =
               Characters.resolve_choice(
                 system,
                 fighter,
                 {"class", "fighter"},
                 "starting_weapon",
                 "longsword"
               )

      assert List.last(character.decisions) ==
               %Decision{
                 scope: {"class", "fighter"},
                 choice: "starting_weapon",
                 selection: "longsword"
               }

      assert [%{concept_type: "equipment", concept_id: "longsword"}] = character.inventory
    end

    test "refuses what isn't a valid answer", %{system: system} do
      fighter = ClassLevelsFixture.character("fighter")
      scope = {"class", "fighter"}

      assert Characters.resolve_choice(system, fighter, scope, "nope", "longsword") ==
               {:error, {:unknown_choice, scope, "nope"}}

      assert Characters.resolve_choice(system, fighter, scope, "starting_weapon", "dagger") ==
               {:error, {:invalid_selection, "dagger"}}

      {:ok, answered, []} =
        Characters.resolve_choice(system, fighter, scope, "starting_weapon", "longsword")

      assert Characters.resolve_choice(system, answered, scope, "starting_weapon", "longsword") ==
               {:error, {:choice_already_made, "starting_weapon"}}

      wizard = ClassLevelsFixture.character("wizard")

      assert Characters.resolve_choice(system, wizard, scope, "starting_weapon", "longsword") ==
               {:error, {:concept_not_held, scope}}
    end
  end

  describe "a sub-choice that ends a grant" do
    # The grants fixture, with Battle Focus granted while the attack bonus
    # is under 4, and a barbarian fighting style choice (Archery gives 2).
    setup do
      {:ok, data} =
        GrantsFixture.load_modified(fn dir ->
          GrantsFixture.replace_in(
            dir,
            "concepts/classes.toml",
            ~s|when = "condition('raging').applied"|,
            ~s|when = "character_trait('attack_bonus').bonus < 4"|
          )

          File.write!(
            Path.join(dir, "concepts/classes.toml"),
            """

            [class.barbarian.choices.style]
            type = "fighting_style"
            options = ["archery", "defense"]
            """,
            [:append]
          )
        end)

      %{system: GrantsFixture.build_system!(data)}
    end

    test "deletes the answers under it", %{system: system} do
      focus = %Decision{
        scope: {"feature", "battle_focus"},
        choice: "skill",
        selection: "athletics"
      }

      barbarian = GrantsFixture.character("barbarian", decisions: [focus])

      {:ok, character, []} =
        Characters.resolve_choice(system, barbarian, {"class", "barbarian"}, "style", "archery")

      refute focus in character.decisions
    end
  end

  describe "a building choice" do
    setup do
      %{system: TablesFixture.system!()}
    end

    defp without_background(decisions \\ []) do
      %Character{
        name: "Test",
        generated_values: %{{"ability", "strength", "score"} => 10},
        decisions: decisions,
        metadata: %Metadata{
          slug: "test",
          rule_system: "tables_test",
          rule_system_version: "0.0.1"
        }
      }
    end

    test "adds a missing one as a root decision", %{system: system} do
      character = without_background()

      assert [%{concept_type: "background"}] =
               Characters.missing_building_choices(system, character)

      {:ok, character, []} =
        Characters.resolve_choice(system, character, nil, "background", "acolyte")

      assert character.decisions == [
               %Decision{scope: nil, choice: "background", selection: "acolyte"}
             ]

      assert Characters.missing_building_choices(system, character) == []
    end

    test "refuses what isn't a missing building choice", %{system: system} do
      acolyte =
        without_background([%Decision{scope: nil, choice: "background", selection: "acolyte"}])

      assert Characters.resolve_choice(system, acolyte, nil, "background", "acolyte") ==
               {:error, {:building_choice_made, "background"}}

      assert Characters.resolve_choice(system, without_background(), nil, "feat", "lucky") ==
               {:error, {:not_a_building_choice, "feat"}}

      assert Characters.resolve_choice(system, without_background(), nil, "background", "lucky") ==
               {:error, {:not_a_building_option, "background", "lucky"}}
    end

    test "refuses an instantiated character, which has none", %{system: system} do
      system =
        put_in(system.concept_metadata[{"feat", "golem"}], %{
          "name" => "Golem",
          "fixed_values" => %{"ability('strength').score" => 10}
        })

      golem = without_background([%Decision{scope: nil, choice: "feat", selection: "golem"}])

      assert Characters.missing_building_choices(system, golem) == []

      assert Characters.resolve_choice(system, golem, nil, "background", "acolyte") ==
               {:error, {:instantiated, "background"}}
    end
  end
end
