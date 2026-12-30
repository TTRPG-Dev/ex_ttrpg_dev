defmodule ExTTRPGDev.Characters.PreparedKeptResourcesTest do
  # Preparing an item (Characters.activate/4) or adding one from a
  # progression (add_to_typed_inventory/4) changes the character's items
  # like add_item/5 does, so a kept resource whose max that moves records
  # the clamp and runs on_depleted at 0 (#218).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem, Metadata}
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.ClassLevelsFixture
  import ExTTRPGDevTest.Evaluated, only: [resources!: 2]

  # The attunement fixture (hit points from vitality, kept, spending luck
  # at 0), with the sage a prepared caster of spells whose prepared Aid
  # adds 10 vitality.
  setup_all do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_prep_#{System.unique_integer([:positive])}")
    File.cp_r!(Path.expand("../fixtures/attunement", __DIR__), dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    File.mkdir_p!(Path.join(dir, "schemas"))

    File.write!(Path.join(dir, "schemas/background.toml"), """
    [fields.preparation_mode]
    type = "string"

    [fields.preparation_pool]
    type = "string"
    """)

    File.write!(Path.join(dir, "schemas/spell.toml"), """
    [fields.spell_level]
    type = "integer"

    [fields.classes]
    type = "list"
    of = {type = "concept", concept_type = "background"}
    """)

    File.write!(
      Path.join(dir, "module.toml"),
      "\n[[concept_type]]\nid = \"spell\"\nname = \"Spell\"\nlevel_field = \"spell_level\"\n",
      [:append]
    )

    replace_in(dir, "concepts/core.toml", ~s([background.sage]\nname = "Sage"\n), """
    [background.sage]
    name = "Sage"
    preparation_mode = "prepared"
    preparation_pool = "class_spells"
    preparation_cap.formula = "2"
    max_spell_level.formula = "1"
    """)

    File.write!(Path.join(dir, "concepts/spells.toml"), """
    [spell.aid]
    name = "Aid"
    spell_level = 1
    classes = ["sage"]
    requires_field = "prepared"
    contributes = [{target = "character_trait('vitality').points", value = 10}]
    """)

    File.write!(Path.join(dir, "inventory_rules.toml"), "\n" <> spell_rules(), [:append])

    %{system: ClassLevelsFixture.build_system!(Loader.load!(dir))}
  end

  defp spell_rules do
    """
    [inventory_type.spell]
    activate_command = "prepare"
    activation_field = "prepared"

    [inventory_type.spell.schema.prepared]
    type    = "boolean"
    default = false

    [[inventory_type.spell.add_on_progression]]
    progression   = "cantrips"
    auto_activate = true

    [inventory_type.spell.preparation]
    mode_field      = "preparation_mode"
    activation_mode = "prepared"
    pool_field      = "preparation_pool"
    cap_field       = "preparation_cap"
    max_level_field = "max_spell_level"

    [inventory_type.spell.preparation.pool.class_spells]
    class_filter_field = "classes"
    management         = "add_remove"
    """
  end

  defp replace_in(dir, file, from, to) do
    path = Path.join(dir, file)
    content = File.read!(path)
    unless String.contains?(content, from), do: raise("#{file} lacks #{inspect(from)}")
    File.write!(path, String.replace(content, from, to))
  end

  defp sage(inventory \\ []) do
    %Character{
      name: "Test",
      generated_values: %{{"ability", "wisdom", "score"} => 10},
      decisions: [%Decision{scope: nil, choice: "background", selection: "sage"}],
      inventory: inventory,
      metadata: %Metadata{
        slug: "test",
        rule_system: "attunement_test",
        rule_system_version: "0.0.1"
      }
    }
  end

  defp hit_points_and_luck(system, character) do
    resources = resources!(system, character)
    {resources["hit_points"], resources["luck"].current}
  end

  test "unpreparing records the clamp and runs on_depleted", %{system: system} do
    {:ok, aid} = InventoryItem.new("spell", "aid", system.inventory_rules, %{"prepared" => true})
    character = sage([aid])
    assert {%{current: 10, max: 10}, 1} = hit_points_and_luck(system, character)

    {:ok, character} = Characters.activate(system, character, "spell", [])
    assert {%{current: 0, max: 0}, 0} = hit_points_and_luck(system, character)

    # Kept at 0 when the max comes back, rather than refilling.
    {:ok, character} = Characters.activate(system, character, "spell", ["aid"])
    assert {%{current: 0, max: 10}, 0} = hit_points_and_luck(system, character)
  end

  test "a character that can't be evaluated is an error", %{system: system} do
    character = %{sage() | generated_values: %{}}

    failed =
      {:error, {:evaluation_failed, {:missing_generated_value, {"ability", "wisdom", "score"}}}}

    assert Characters.preparation_state(system, character, "spell") == failed
    assert Characters.activate(system, character, "spell", ["aid"]) == failed
  end

  test "an item added from a progression records it too", %{system: system} do
    {:ok, character} = Characters.add_to_typed_inventory(system, sage(), "cantrips", "aid")
    assert [%{fields: %{"prepared" => true}}] = character.inventory
    assert {%{current: 0, max: 10}, 1} = hit_points_and_luck(system, character)
  end
end
