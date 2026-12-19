defmodule ExTTRPGDev.Characters.ActivationTest do
  # Activation prerequisites (#285): setting an item field true is refused
  # while the character doesn't meet the concept's `requires` for it, by
  # every way a field is set (add_item/5, set_item_field/5, activate/4).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{AppliedConcept, Decision, Effects, InventoryItem}
  alias ExTTRPGDevTest.ActivationFixture

  setup_all do
    %{system: ActivationFixture.system!()}
  end

  defp item(system, type, id, fields \\ %{}) do
    {:ok, item} = InventoryItem.new(type, id, system.inventory_rules, fields)
    item
  end

  defp holding(alignment, items), do: ActivationFixture.character(alignment, inventory: items)

  defp not_met(field), do: {:error, {:requirement_not_met, "naveket", field}}

  describe "set_item_field/5" do
    test "sets a gated field true for a character who meets the requirement", %{system: system} do
      character = holding("true_neutral", [item(system, "equipment", "naveket")])

      assert {:ok, character} = Characters.set_item_field(system, character, 0, "equipped", true)
      assert [%{fields: %{"equipped" => true}}] = character.inventory
    end

    test "refuses it, changing nothing, for one who doesn't", %{system: system} do
      character = holding("lawful_good", [item(system, "equipment", "naveket")])

      assert Characters.set_item_field(system, character, 0, "equipped", true) ==
               not_met("equipped")
    end

    test "never refuses setting it false, or true when it already is", %{system: system} do
      character =
        holding("lawful_good", [item(system, "equipment", "naveket", %{"equipped" => true})])

      assert {:ok, _} = Characters.set_item_field(system, character, 0, "equipped", true)

      assert {:ok, unequipped} =
               Characters.set_item_field(system, character, 0, "equipped", false)

      assert [%{fields: %{"equipped" => false}}] = unequipped.inventory
    end

    test "leaves an item without a requirement alone", %{system: system} do
      character = holding("lawful_good", [item(system, "equipment", "dagger")])
      assert {:ok, _} = Characters.set_item_field(system, character, 0, "equipped", true)
    end

    test "checks the cap first: an attempt the cap rules out isn't made", %{system: system} do
      daggers = for _ <- 1..3, do: item(system, "equipment", "dagger", %{"attuned" => true})
      character = holding("lawful_good", daggers ++ [item(system, "equipment", "naveket")])

      assert Characters.set_item_field(system, character, 3, "attuned", true) ==
               {:error, {:cap_reached, "attuned", 3}}
    end

    test "an item set while the requirement held stays set after it stops", %{system: system} do
      character = holding("true_neutral", [item(system, "equipment", "naveket")])
      {:ok, character} = Characters.set_item_field(system, character, 0, "equipped", true)

      decisions =
        Enum.map(character.decisions, fn
          %Decision{choice: "alignment"} = d -> %{d | selection: "lawful_good"}
          d -> d
        end)

      character = %{character | decisions: decisions}
      {:ok, resolved} = Effects.resolved_nodes(system, character)
      assert resolved[{"character_trait", "alignment", "neutral"}] == 0
      assert [%{fields: %{"equipped" => true}}] = character.inventory
      assert {:ok, _} = Characters.set_item_field(system, character, 0, "equipped", true)
    end

    test "a requirement that doesn't evaluate to a condition is an error", %{system: system} do
      system =
        put_in(
          system.concept_metadata[{"equipment", "naveket"}]["activation"]["equipped"]["requires"],
          "dice(1, 4)"
        )

      character = holding("true_neutral", [item(system, "equipment", "naveket")])

      assert {:error, {:invalid_requirement, "naveket", "equipped", {:not_a_condition, _dice}}} =
               Characters.set_item_field(system, character, 0, "equipped", true)
    end
  end

  describe "add_item/5" do
    test "refuses an item with a gated field true, adding nothing", %{system: system} do
      character = holding("lawful_good", [])

      assert Characters.add_item(system, character, "equipment", "naveket", %{"equipped" => true}) ==
               not_met("equipped")

      assert {:ok, %{inventory: [%{fields: %{"equipped" => false}}]}} =
               Characters.add_item(system, character, "equipment", "naveket")
    end

    test "adds it for a character who meets the requirement", %{system: system} do
      assert {:ok, %{inventory: [%{fields: %{"equipped" => true}}]}} =
               Characters.add_item(
                 system,
                 holding("true_neutral", []),
                 "equipment",
                 "naveket",
                 %{"equipped" => true}
               )
    end
  end

  describe "activate/4" do
    test "prepares a gated spell for a character who meets the requirement", %{system: system} do
      assert {:ok, character} =
               Characters.activate(system, holding("true_neutral", []), "spell", ["sanctuary"])

      assert [%{concept_id: "sanctuary", fields: %{"prepared" => true}}] = character.inventory
    end

    test "refuses the whole call for one who doesn't", %{system: system} do
      assert Characters.activate(system, holding("lawful_good", []), "spell", [
               "bless",
               "sanctuary"
             ]) ==
               {:error, {:requirement_not_met, "sanctuary", "prepared"}}
    end

    test "never refuses keeping a spell already prepared", %{system: system} do
      character =
        holding("lawful_good", [item(system, "spell", "sanctuary", %{"prepared" => true})])

      assert {:ok, character} =
               Characters.activate(system, character, "spell", ["sanctuary", "bless"])

      assert Enum.map(character.inventory, & &1.concept_id) == ["sanctuary", "bless"]
    end
  end

  describe "activate/4 with a pool that flips held items (toggle_field)" do
    # A hermit whose spellbook holds sanctuary, holding `items`.
    defp hermit(alignment, items) do
      character = holding(alignment, items)

      decisions =
        Enum.map(character.decisions, fn
          %Decision{choice: "background"} = d -> %{d | selection: "hermit"}
          d -> d
        end)

      spellbook = %Decision{
        scope: {"background", "hermit"},
        choice: "spellbook",
        selection: "sanctuary"
      }

      %{character | decisions: decisions ++ [spellbook]}
    end

    test "gates a held spell it prepares", %{system: system} do
      character = hermit("lawful_good", [item(system, "spell", "sanctuary")])

      assert Characters.activate(system, character, "spell", ["sanctuary"]) ==
               {:error, {:requirement_not_met, "sanctuary", "prepared"}}

      assert {:ok, %{inventory: [%{fields: %{"prepared" => true}}]}} =
               Characters.activate(
                 system,
                 hermit("true_neutral", [item(system, "spell", "sanctuary")]),
                 "spell",
                 ["sanctuary"]
               )
    end

    test "doesn't gate a spell it doesn't hold, which preparing leaves alone", %{system: system} do
      character = hermit("lawful_good", [])

      assert {:ok, %{inventory: []}} =
               Characters.activate(system, character, "spell", ["sanctuary"])
    end

    test "gates a second copy it switches on beside one already prepared", %{system: system} do
      character =
        hermit("lawful_good", [
          item(system, "spell", "sanctuary", %{"prepared" => true}),
          item(system, "spell", "sanctuary")
        ])

      assert Characters.activate(system, character, "spell", ["sanctuary"]) ==
               {:error, {:requirement_not_met, "sanctuary", "prepared"}}
    end
  end

  describe "on_refused" do
    # Naveket's attunement gives a refused character a level of exhaustion.
    defp refused, do: {:requirement_not_met, "naveket", "attuned"}

    defp exhaustion(character),
      do: Enum.find_value(character.applied_concepts, &(&1.id == "exhaustion" && &1.level))

    test "applies the consequence, leaving the field as it was", %{system: system} do
      character = holding("lawful_good", [item(system, "equipment", "naveket")])
      reason = refused()

      assert {:refused, character, ^reason, :applied} =
               Characters.set_item_field(system, character, 0, "attuned", true)

      assert exhaustion(character) == 1
      assert [%{fields: %{"attuned" => false}}] = character.inventory

      # Each attempt is one: a second costs another level.
      assert {:refused, character, ^reason, :applied} =
               Characters.set_item_field(system, character, 0, "attuned", true)

      assert exhaustion(character) == 2
    end

    test "reports a consequence that changes nothing as not applied", %{system: system} do
      {:ok, character} =
        Characters.apply_concept(
          system,
          holding("lawful_good", [item(system, "equipment", "naveket")]),
          "condition",
          "exhaustion",
          level: 6
        )

      assert Characters.set_item_field(system, character, 0, "attuned", true) ==
               {:refused, character, refused(), {:not_applied, :no_change}}

      # Saved before #259, without durations: the default, so the same.
      saved = %AppliedConcept{type: "condition", id: "exhaustion", level: 6, durations: nil}
      character = %{character | applied_concepts: [saved]}

      assert Characters.set_item_field(system, character, 0, "attuned", true) ==
               {:refused, character, refused(), {:not_applied, :no_change}}
    end

    test "reports one that can't be applied, still refusing", %{system: system} do
      # A system changed under the caller: the load checks the consequence.
      system = put_in(system.module.appliable_concept_types, [])
      character = holding("lawful_good", [item(system, "equipment", "naveket")])

      assert Characters.set_item_field(system, character, 0, "attuned", true) ==
               {:refused, character, refused(), {:not_applied, {:not_appliable, "condition"}}}
    end

    test "add_item/5 adds nothing, but the attempt still costs", %{system: system} do
      assert {:refused, character, {:requirement_not_met, "naveket", "attuned"}, :applied} =
               Characters.add_item(
                 system,
                 holding("lawful_good", []),
                 "equipment",
                 "naveket",
                 %{"attuned" => true}
               )

      assert character.inventory == []
      assert exhaustion(character) == 1
    end

    test "a neutral character attunes it, and its effects apply", %{system: system} do
      character = holding("true_neutral", [item(system, "equipment", "naveket")])
      bonus = {"character_trait", "attack_bonus", "bonus"}

      {:ok, resolved} = Effects.resolved_nodes(system, character)
      assert resolved[bonus] == 0

      assert {:ok, character} = Characters.set_item_field(system, character, 0, "attuned", true)
      assert character.applied_concepts == []
      {:ok, resolved} = Effects.resolved_nodes(system, character)
      assert resolved[bonus] == 2
    end
  end
end
