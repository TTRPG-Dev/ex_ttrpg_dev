defmodule ExTTRPGDev.RuleSystem.ActivationRulesTest do
  # Loading activation prerequisites (#285): `activation.<field>.requires`
  # and `on_refused` on concepts of an inventory type.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.ActivationRules
  alias ExTTRPGDevTest.ActivationFixture

  import ActivationFixture, only: [load_modified: 1, append_core: 2, replace_in: 4]

  defp invalid(message), do: {:error, {:invalid_activation, message}}

  test "the fixture loads, and its requirements read back" do
    system = ActivationFixture.system!()

    assert ActivationRules.requirement(
             system.concept_metadata,
             {"equipment", "naveket"},
             "attuned"
           ) ==
             %{
               requires: "character_trait('alignment').neutral == 1",
               on_refused: {{"condition", "exhaustion"}, [add_levels: 1]}
             }

    assert %{on_refused: nil} =
             ActivationRules.requirement(
               system.concept_metadata,
               {"equipment", "naveket"},
               "equipped"
             )

    assert ActivationRules.requirement(
             system.concept_metadata,
             {"equipment", "dagger"},
             "equipped"
           ) ==
             nil
  end

  describe "load fails on" do
    test "activation on a concept that isn't of an inventory type" do
      assert load_modified(fn dir ->
               append_core(dir, """
               [alignment.chaotic_evil]
               name = "Chaotic Evil"
               activation.equipped.requires = "1"
               """)
             end) ==
               invalid(
                 "alignment('chaotic_evil').activation is only for concepts of an inventory " <>
                   "type, and alignment isn't one"
               )
    end

    test "activation that isn't a table" do
      assert load_modified(fn dir ->
               append_core(dir, ~s|[equipment.club]\nname = "Club"\nactivation = "equipped"\n|)
             end) ==
               invalid(
                 ~s|equipment('club').activation must be a table of item fields, got: "equipped"|
               )
    end

    test "a field the type doesn't have, or that isn't boolean" do
      assert load_modified(fn dir ->
               append_core(
                 dir,
                 ~s|[equipment.club]\nname = "Club"\nactivation.wielded.requires = "1"\n|
               )
             end) ==
               invalid(
                 ~s|equipment('club').activation.wielded: "wielded" isn't a field of equipment items|
               )

      assert load_modified(fn dir ->
               File.write!(
                 Path.join(dir, "inventory_rules.toml"),
                 "\n[inventory_type.equipment.schema.charges]\ntype = \"integer\"\ndefault = 0\n",
                 [:append]
               )

               append_core(
                 dir,
                 ~s|[equipment.club]\nname = "Club"\nactivation.charges.requires = "1"\n|
               )
             end) ==
               invalid(~s|equipment('club').activation.charges: "charges" isn't a boolean field|)
    end

    test "an entry with unknown keys, without requires, or that isn't a table" do
      assert load_modified(fn dir ->
               append_core(dir, """
               [equipment.club]
               name = "Club"
               activation.equipped = {requires = "1", when = "1"}
               """)
             end) == invalid("equipment('club').activation.equipped has unknown keys: when")

      assert load_modified(fn dir ->
               append_core(dir, """
               [equipment.club]
               name = "Club"
               activation.equipped = {on_refused = {applies = {type = "condition", id = "exhaustion", add_levels = 1}}}
               """)
             end) == invalid("equipment('club').activation.equipped needs requires")

      assert load_modified(fn dir ->
               append_core(dir, ~s|[equipment.club]\nname = "Club"\nactivation.equipped = "1"\n|)
             end) ==
               invalid(
                 ~s|equipment('club').activation.equipped must be a table of requires and on_refused, got: "1"|
               )
    end

    test "a requires that isn't a string, doesn't parse, or reads a missing node" do
      club =
        &append_core(
          &1,
          ~s|[equipment.club]\nname = "Club"\nactivation.equipped.requires = #{&2}\n|
        )

      assert load_modified(&club.(&1, "true")) ==
               invalid(
                 "equipment('club').activation.equipped.requires must be a formula string, got: true"
               )

      assert {:error,
              {:invalid_activation, "equipment('club').activation.equipped.requires: " <> _}} =
               load_modified(&club.(&1, ~s|"1 +"|))

      assert load_modified(&club.(&1, ~s|"character_trait('alignment').chaotic == 1"|)) ==
               {:error,
                {:undefined_ref,
                 "character_trait('alignment').chaotic referenced but not defined " <>
                   "(in equipment('club').activation.equipped.requires)"}}
    end

    test "an on_refused that isn't only applies, or whose applies a resource action's would fail on" do
      club =
        &append_core(&1, """
        [equipment.club]
        name = "Club"
        activation.equipped = {requires = "1", on_refused = #{&2}}
        """)

      assert load_modified(&club.(&1, ~s|{spends = {resource = "x", amount = 1}}|)) ==
               invalid(
                 "equipment('club').activation.equipped.on_refused must be a table of applies, " <>
                   ~s|got: %{"spends" => %{"amount" => 1, "resource" => "x"}}|
               )

      assert load_modified(&club.(&1, ~s|{applies = {type = "condition", id = "cursed"}}|)) ==
               invalid(
                 "equipment('club').activation.equipped.on_refused.applies names " <>
                   "condition('cursed'), which isn't a declared concept"
               )

      assert load_modified(&club.(&1, ~s|{applies = {type = "alignment", id = "lawful_good"}}|)) ==
               invalid(
                 "equipment('club').activation.equipped.on_refused.applies.type names " <>
                   ~s|"alignment", which isn't one of the system's appliable_concept_types|
               )

      assert load_modified(&club.(&1, ~s|{applies = {type = "condition", id = "exhaustion"}}|)) ==
               invalid(
                 "equipment('club').activation.equipped.on_refused.applies needs level " <>
                   "or add_levels: the concept has levels"
               )
    end

    test "a field that defaults to true" do
      assert load_modified(fn dir ->
               replace_in(
                 dir,
                 "inventory_rules.toml",
                 "[inventory_type.equipment.schema.equipped]\ntype    = \"boolean\"\ndefault = false",
                 "[inventory_type.equipment.schema.equipped]\ntype    = \"boolean\"\ndefault = true"
               )
             end) ==
               invalid(
                 "equipment('naveket').activation.equipped: equipped defaults to true, so items " <>
                   "would get it without the check; gate a field that defaults to false"
               )
    end

    test "the activation_field of a type with add_on_progression" do
      assert load_modified(fn dir ->
               File.write!(
                 Path.join(dir, "inventory_rules.toml"),
                 "\n[[inventory_type.spell.add_on_progression]]\nprogression = \"cantrips\"\nauto_activate = true\n",
                 [:append]
               )
             end) ==
               invalid(
                 "spell('sanctuary').activation.prepared: prepared is the activation_field of a " <>
                   "type with add_on_progression, which may set it true without the check"
               )
    end

    test "starting equipment that sets a gated field true" do
      starting = fn fields ->
        fn dir ->
          replace_in(
            dir,
            "concepts/core.toml",
            ~s|[background.acolyte]\nname = "Acolyte"\n|,
            """
            [background.acolyte]
            name = "Acolyte"
            starting_equipment = [{type = "equipment", id = "naveket", fields = #{fields}}]
            """
          )
        end
      end

      assert load_modified(starting.("{equipped = true}")) ==
               invalid(
                 "background('acolyte').starting_equipment sets equipment('naveket').equipped, " <>
                   "which has an activation requirement; an item starts with it false and is " <>
                   "set true through Characters.set_item_field/5"
               )

      assert load_modified(starting.("{equipped = false}")) == :ok
    end
  end
end
