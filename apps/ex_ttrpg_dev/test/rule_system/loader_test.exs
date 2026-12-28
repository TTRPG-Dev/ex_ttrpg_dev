defmodule ExTTRPGDev.RuleSystem.LoaderTest do
  # Not async: tests here assert a captured log is empty, and capture_log
  # records every process's log lines, so warnings that async tests log
  # on purpose (e.g. resource_rules_test.exs) would leak in and fail them
  # intermittently. Sync modules run after all async ones, with nothing
  # else logging alongside.
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog
  alias ExTTRPGDev.RuleSystem.{Dice, InventoryRules, Loader, Node, RuleModule}

  defp dnd_path do
    Application.app_dir(:ex_ttrpg_dev, "priv/system_configs/dnd_5e_srd")
  end

  # Creates a temporary rule system directory with a minimal module.toml,
  # calls fun/1 with the dir path, then cleans up.
  defp with_tmp_system(concept_types \\ ["ability", "feat"], fun) do
    dir =
      System.tmp_dir!() |> Path.join("ex_ttrpg_loader_test_#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)

    concept_types_toml =
      Enum.map_join(concept_types, "\n", fn t ->
        "\n[[concept_type]]\nid = \"#{t}\"\nname = \"#{String.capitalize(t)}\""
      end)

    File.write!(Path.join(dir, "module.toml"), """
    [module]
    name = "Test System"
    slug = "test_system"
    version = "0.0.1"
    #{concept_types_toml}
    """)

    try do
      fun.(dir)
    after
      File.rm_rf!(dir)
    end
  end

  test "load/1 succeeds for dnd_5e_srd" do
    assert {:ok, data} = Loader.load(dnd_path())
    assert %RuleModule{slug: "dnd_5e_srd"} = data.module
  end

  test "load/1 returns error for non-existent path" do
    assert {:error, _} = Loader.load("/nonexistent/path")
  end

  test "load/1 returns all six ability node groups" do
    {:ok, data} = Loader.load(dnd_path())
    attrs = ~w(strength dexterity constitution wisdom intelligence charisma)

    for attr <- attrs do
      assert Map.has_key?(data.nodes, {"ability", attr, "base_score"}),
             "Missing base_score for #{attr}"

      assert Map.has_key?(data.nodes, {"ability", attr, "total_score"}),
             "Missing total_score for #{attr}"

      assert Map.has_key?(data.nodes, {"ability", attr, "modifier"}),
             "Missing modifier for #{attr}"
    end
  end

  test "load/1 nodes have correct types" do
    {:ok, data} = Loader.load(dnd_path())

    assert %Node{type: :generated} = data.nodes[{"ability", "dexterity", "base_score"}]
    assert %Node{type: :accumulator} = data.nodes[{"ability", "dexterity", "total_score"}]
    assert %Node{type: :formula} = data.nodes[{"ability", "dexterity", "modifier"}]
  end

  test "load/1 skill nodes are accumulators referencing correct abilities" do
    {:ok, data} = Loader.load(dnd_path())

    assert Map.has_key?(data.nodes, {"skill", "acrobatics", "modifier"})
    %Node{type: :accumulator, base: base} = data.nodes[{"skill", "acrobatics", "modifier"}]
    assert String.contains?(base, "ability('dexterity')")

    assert Map.has_key?(data.nodes, {"skill", "athletics", "modifier"})
    %Node{type: :accumulator, base: base} = data.nodes[{"skill", "athletics", "modifier"}]
    assert String.contains?(base, "ability('strength')")
  end

  test "load/1 returns the standard rolling method" do
    {:ok, data} = Loader.load(dnd_path())
    assert Map.has_key?(data.rolling_methods, "standard")
  end

  test "load/1 standard rolling method has correct configuration" do
    {:ok, data} = Loader.load(dnd_path())
    standard = data.rolling_methods["standard"]
    assert standard.dice == "4d6"
    assert standard.drop == "lowest"
    assert standard.default == true
  end

  test "load/1 returns concept metadata for abilities" do
    {:ok, data} = Loader.load(dnd_path())
    dex_meta = data.concept_metadata[{"ability", "dexterity"}]
    assert dex_meta["name"] == "Dexterity"
    assert dex_meta["abbreviation"] == "DEX"
  end

  test "load/1 returns concept metadata for languages" do
    {:ok, data} = Loader.load(dnd_path())
    assert Map.has_key?(data.concept_metadata, {"language", "common"})
  end

  test "load!/1 raises for non-existent path" do
    assert_raise RuntimeError, ~r/Failed to load rule system/, fn ->
      Loader.load!("/nonexistent/path")
    end
  end

  test "load/1 parses contributes entries into the effects list" do
    with_tmp_system(fn dir ->
      File.mkdir_p!(Path.join([dir, "concepts", "ability"]))
      File.mkdir_p!(Path.join([dir, "concepts", "feat"]))

      File.write!(Path.join([dir, "concepts", "ability", "abilities.toml"]), """
      [ability.strength]
      name = "Strength"
      base_score.type = "generated"
      base_score.method = "standard"
      total_score.type = "accumulator"
      total_score.base = "ability('strength').base_score"
      """)

      File.write!(Path.join([dir, "concepts", "feat", "feats.toml"]), """
      [feat.toughness]
      name = "Toughness"

      [[feat.toughness.contributes]]
      target = "ability('strength').total_score"
      value = 2
      when = "item.equipped"

      [[feat.toughness.contributes]]
      target = "ability('strength').total_score"
      value = 1
      """)

      assert {:ok, data} = Loader.load(dir)
      assert length(data.effects) == 2
      [conditional, unconditional] = data.effects
      assert conditional.target == {"ability", "strength", "total_score"}
      assert conditional.value == 2
      assert conditional.when == "item.equipped"
      assert unconditional.when == nil
    end)
  end

  test "load/1 refuses a declared type's concept that isn't a table" do
    with_tmp_system(fn dir ->
      File.mkdir_p!(Path.join(dir, "concepts"))
      File.write!(Path.join([dir, "concepts", "feats.toml"]), "[feat]\nalert = 5\n")

      assert {:error, {:concept_not_a_table, "concepts/feats.toml", "feat", "alert"}} =
               Loader.load(dir)
    end)
  end

  test "load/1 still skips non-table entries under an undeclared type" do
    with_tmp_system(fn dir ->
      File.mkdir_p!(Path.join(dir, "concepts"))
      File.write!(Path.join([dir, "concepts", "spells.toml"]), "[spell]\nfireball = 5\n")

      assert {:ok, _} = Loader.load(dir)
    end)
  end

  test "load/1 preserves contributes list in concept_metadata" do
    {:ok, data} = Loader.load(dnd_path())
    meta = data.concept_metadata[{"race", "half_elf"}]
    assert is_list(meta["contributes"])
    assert Enum.all?(meta["contributes"], &(is_map(&1) and Map.has_key?(&1, "target")))
  end

  test "load/1 expands metadata_contributions via label_filters into effects" do
    with_tmp_system(["class", "equipment"], fn dir ->
      write_label_filter_contribution_system(dir)
      assert {:ok, data} = Loader.load(dir)

      club_effect =
        Enum.find(data.effects, fn e ->
          e.source == {"class", "fighter"} and e.target == {"equipment", "club", "is_proficient"}
        end)

      assert club_effect != nil
      assert club_effect.value == 1
      assert club_effect.when == nil

      refute Enum.any?(data.effects, fn e ->
               e.source == {"class", "fighter"} and
                 e.target == {"equipment", "longsword", "is_proficient"}
             end)
    end)
  end

  test "load/1 expands metadata_contributions by concept name when no label filter matches" do
    with_tmp_system(["class", "equipment"], fn dir ->
      write_name_match_contribution_system(dir)
      assert {:ok, data} = Loader.load(dir)

      assert Enum.find(data.effects, fn e ->
               e.source == {"class", "rogue"} and
                 e.target == {"equipment", "rapier", "is_proficient"}
             end)

      refute Enum.any?(data.effects, fn e ->
               e.source == {"class", "rogue"} and
                 e.target == {"equipment", "longsword", "is_proficient"}
             end)
    end)
  end

  test "load/1 returns inventory_rules for dnd_5e_srd" do
    assert {:ok, data} = Loader.load(dnd_path())
    rules = data.inventory_rules
    assert InventoryRules.inventoriable?(rules, "equipment")
    assert InventoryRules.inventoriable?(rules, "spell")
    refute InventoryRules.inventoriable?(rules, "language")
  end

  test "load/1 equipment schema has equipped field in inventory_rules for dnd_5e_srd" do
    assert {:ok, data} = Loader.load(dnd_path())
    schema = InventoryRules.type_schema(data.inventory_rules, "equipment")
    assert Map.has_key?(schema, "equipped")
    refute Map.has_key?(schema, "condition")
  end

  test "load/1 parses inventory_rules.toml when present" do
    with_tmp_system(["equipment"], fn dir ->
      File.write!(Path.join(dir, "inventory_rules.toml"), """
      [inventory_type.equipment]
      activate_command   = "equip"
      activation_field   = "equipped"

      [inventory_type.equipment.schema.equipped]
      type    = "boolean"
      default = false
      """)

      assert {:ok, data} = Loader.load(dir)
      assert InventoryRules.inventoriable?(data.inventory_rules, "equipment")
      refute InventoryRules.inventoriable?(data.inventory_rules, "language")
      schema = InventoryRules.type_schema(data.inventory_rules, "equipment")
      assert %{type: :boolean, default: false} = schema["equipped"]
    end)
  end

  # 18 skills, each with a proficiency and a modifier node.
  test "load/1 returns 36 skill nodes" do
    {:ok, data} = Loader.load(dnd_path())

    skill_nodes =
      data.nodes
      |> Map.keys()
      |> Enum.count(fn {type, _id, _field} -> type == "skill" end)

    assert skill_nodes == 36
  end

  test "load/1 registers equipment and currency concept types" do
    {:ok, data} = Loader.load(dnd_path())

    concept_type_ids = Enum.map(data.module.concept_types, & &1.id)

    assert "equipment" in concept_type_ids
    assert "currency" in concept_type_ids
  end

  test "load/1 registers saving_throw concept type" do
    {:ok, data} = Loader.load(dnd_path())

    concept_type_ids = Enum.map(data.module.concept_types, & &1.id)
    assert "saving_throw" in concept_type_ids
  end

  test "load/1 returns all six saving throw modifier nodes" do
    {:ok, data} = Loader.load(dnd_path())
    abilities = ~w(strength dexterity constitution wisdom intelligence charisma)

    for ability <- abilities do
      assert Map.has_key?(data.nodes, {"saving_throw", ability, "modifier"}),
             "Missing modifier for saving_throw #{ability}"
    end
  end

  test "load/1 saving throw modifier nodes are accumulators referencing the correct ability" do
    {:ok, data} = Loader.load(dnd_path())

    for ability <- ~w(strength dexterity constitution wisdom intelligence charisma) do
      node = data.nodes[{"saving_throw", ability, "modifier"}]
      assert %Node{type: :accumulator} = node
      assert String.contains?(node.base, "ability('#{ability}').modifier")
    end
  end

  test "load/1 registers character_trait concept type" do
    {:ok, data} = Loader.load(dnd_path())
    concept_type_ids = Enum.map(data.module.concept_types, & &1.id)
    assert "character_trait" in concept_type_ids
  end

  test "load/1 returns proficiency_bonus as an accumulator referencing character_level" do
    {:ok, data} = Loader.load(dnd_path())
    node = data.nodes[{"character_trait", "proficiency_bonus", "bonus"}]
    assert %Node{type: :accumulator, base: base} = node
    assert String.contains?(base, "character_trait('character_level').level")
  end

  test "load/1 returns experience_points as an accumulator node" do
    {:ok, data} = Loader.load(dnd_path())

    assert %Node{type: :accumulator, base: "0"} =
             data.nodes[{"character_trait", "experience_points", "total"}]
  end

  test "load/1 returns character_level as a mapping node with 20 XP steps" do
    {:ok, data} = Loader.load(dnd_path())
    node = data.nodes[{"character_trait", "character_level", "level"}]
    assert %Node{type: :mapping, steps: steps} = node
    assert length(steps) == 20
    assert List.first(steps) == [0, 1]
    assert List.last(steps) == [355_000, 20]
  end

  test "load/1 returns saving_throw roll definition" do
    {:ok, data} = Loader.load(dnd_path())

    saving_throw_roll =
      Enum.find_value(data.concept_metadata, fn {{type, _id}, meta} ->
        if type == "roll" and meta["target_type"] == "saving_throw", do: meta
      end)

    assert saving_throw_roll["dice"] == "1d20"
    assert saving_throw_roll["bonus_field"] == "modifier"
  end

  test "load/1 returns all 5 currencies with correct conversion rates" do
    {:ok, data} = Loader.load(dnd_path())
    currency_meta = fn id -> data.concept_metadata[{"currency", id}] end

    for {id, rate} <- [copper: 1, silver: 10, electrum: 50, gold: 100, platinum: 1000] do
      assert currency_meta.(to_string(id))["in_copper"] == rate
    end

    assert currency_meta.("gold")["abbreviation"] == "gp"
  end

  test "load/1 returns concept metadata for armor" do
    {:ok, data} = Loader.load(dnd_path())

    assert Map.has_key?(data.concept_metadata, {"equipment", "plate"})
    plate = data.concept_metadata[{"equipment", "plate"}]

    assert %{
             "name" => "Plate",
             "category" => "armor",
             "armor_type" => "heavy",
             "ac_base" => 18,
             "ac_dex_bonus" => false,
             "strength_requirement" => 15,
             "stealth_disadvantage" => true,
             "weight" => 65
           } = plate

    assert_cost(plate, 1500, "gp")

    shield = data.concept_metadata[{"equipment", "shield"}]
    assert shield["armor_type"] == "shield"
    assert shield["ac_bonus"] == 2
  end

  test "load/1 returns concept metadata for weapons" do
    {:ok, data} = Loader.load(dnd_path())

    assert Map.has_key?(data.concept_metadata, {"equipment", "dagger"})
    dagger = data.concept_metadata[{"equipment", "dagger"}]

    assert %{
             "name" => "Dagger",
             "category" => "weapon",
             "weapon_category" => "simple",
             "weapon_type" => "melee",
             "damages" => [%{"dice" => "1d4", "type" => "piercing"}],
             "properties" => ["finesse", "light", "thrown"],
             "range_normal" => 20,
             "range_long" => 60
           } = dagger

    assert_cost(dagger, 2, "gp")

    longsword = data.concept_metadata[{"equipment", "longsword"}]
    assert longsword["weapon_category"] == "martial"
    assert longsword["versatile_damage"] == [%{"dice" => "1d10", "type" => "slashing"}]
  end

  test "load/1 returns concept metadata for adventuring gear" do
    {:ok, data} = Loader.load(dnd_path())

    assert Map.has_key?(data.concept_metadata, {"equipment", "torch"})
    torch = data.concept_metadata[{"equipment", "torch"}]

    assert %{"name" => "Torch", "category" => "adventuring_gear", "weight" => 1} = torch
    assert_cost(torch, 1, "cp")

    assert Map.has_key?(data.concept_metadata, {"equipment", "spyglass"})
    assert Map.has_key?(data.concept_metadata, {"equipment", "arrows"})
  end

  test "load/1 returns all 13 armor items" do
    {:ok, data} = Loader.load(dnd_path())
    assert count_equipment_by_category(data, "armor") == 13
  end

  test "load/1 returns all 37 weapon items" do
    {:ok, data} = Loader.load(dnd_path())
    assert count_equipment_by_category(data, "weapon") == 37
  end

  test "load/1 returns concept metadata for tools" do
    {:ok, data} = Loader.load(dnd_path())

    assert Map.has_key?(data.concept_metadata, {"equipment", "thieves_tools"})
    thieves_tools = data.concept_metadata[{"equipment", "thieves_tools"}]

    assert %{"name" => "Thieves' Tools", "category" => "tool", "tool_type" => "kit"} =
             thieves_tools

    assert_cost(thieves_tools, 25, "gp")

    assert data.concept_metadata[{"equipment", "lute"}]["tool_type"] == "musical_instrument"
    assert data.concept_metadata[{"equipment", "smiths_tools"}]["tool_type"] == "artisans_tool"
  end

  test "load/1 returns all 35 tool items" do
    {:ok, data} = Loader.load(dnd_path())
    assert count_equipment_by_category(data, "tool") == 35
  end

  test "load/1 returns concept metadata for trade goods" do
    {:ok, data} = Loader.load(dnd_path())

    assert Map.has_key?(data.concept_metadata, {"equipment", "platinum"})
    platinum = data.concept_metadata[{"equipment", "platinum"}]

    assert %{"name" => "Platinum (1 lb.)", "category" => "trade_good"} = platinum
    assert_cost(platinum, 500, "gp")

    assert Map.has_key?(data.concept_metadata, {"equipment", "wheat"})
  end

  test "load/1 returns all 23 trade good items" do
    {:ok, data} = Loader.load(dnd_path())
    assert count_equipment_by_category(data, "trade_good") == 23
  end

  test "load/1 returns race concept metadata" do
    {:ok, data} = Loader.load(dnd_path())

    for race <- ~w(human dwarf elf halfling gnome dragonborn half_elf half_orc tiefling) do
      assert Map.has_key?(data.concept_metadata, {"race", race}), "Missing race: #{race}"
    end
  end

  test "load/1 returns subrace metadata for races with subraces" do
    {:ok, data} = Loader.load(dnd_path())

    subraces = ~w(hill_dwarf high_elf lightfoot_halfling rock_gnome)

    for subrace <- subraces do
      assert Map.has_key?(data.concept_metadata, {"race", subrace}), "Missing subrace: #{subrace}"
    end
  end

  test "load/1 parses fighter starting_weapon as an equipment choice granting inventory" do
    {:ok, data} = Loader.load(dnd_path())
    fighter = data.concept_metadata[{"class", "fighter"}]
    weapon_choice = fighter["choices"]["starting_weapon"]
    assert weapon_choice["grants_to"] == "inventory"
    assert weapon_choice["type"] == "equipment"
    assert "longsword" in weapon_choice["options"]
  end

  test "load/1 parses acolyte static starting_equipment" do
    {:ok, data} = Loader.load(dnd_path())
    acolyte = data.concept_metadata[{"background", "acolyte"}]
    equipment = acolyte["starting_equipment"]
    assert is_list(equipment)
    assert Enum.any?(equipment, &(&1["id"] == "holy_symbol_amulet"))
    assert Enum.any?(equipment, &(&1["id"] == "backpack"))
  end

  test "load/1 parses choices into race metadata" do
    {:ok, data} = Loader.load(dnd_path())

    subrace_choice = data.concept_metadata[{"race", "dwarf"}]["choices"]["subrace"]
    assert %{"type" => "race", "required" => true, "options" => options} = subrace_choice
    assert options == ["hill_dwarf"]
  end

  test "load/1 parses race contributes into the effects list" do
    {:ok, data} = Loader.load(dnd_path())

    human_bonuses =
      Enum.filter(data.effects, fn e -> e.source == {"race", "human"} end)

    assert length(human_bonuses) == 7

    constitution_bonus =
      Enum.find(data.effects, fn e ->
        e.source == {"race", "dwarf"} and
          e.target == {"ability", "constitution", "total_score"}
      end)

    assert constitution_bonus != nil
    assert constitution_bonus.value == 2
    assert constitution_bonus.when == nil
  end

  defp assert_cost(item, amount, currency) do
    assert item["cost"]["amount"] == amount
    assert item["cost"]["currency"] == currency
  end

  defp count_equipment_by_category(data, category) do
    Enum.count(data.concept_metadata, fn {{type, _id}, meta} ->
      type == "equipment" and meta["category"] == category
    end)
  end

  # Writes a minimal class+equipment system with label_filter-based
  # metadata_contributions for testing the expansion path.
  defp write_label_filter_contribution_system(dir) do
    File.mkdir_p!(Path.join([dir, "concepts", "class"]))
    File.mkdir_p!(Path.join([dir, "concepts", "equipment"]))

    File.write!(Path.join([dir, "concepts", "class", "classes.toml"]), """
    [class.fighter]
    name = "Fighter"
    weapon_proficiencies = ["Simple Weapons"]
    """)

    File.write!(Path.join([dir, "concepts", "equipment", "weapons.toml"]), """
    [equipment.club]
    name = "Club"
    weapon_category = "simple"
    is_proficient.type = "accumulator"
    is_proficient.base = "0"

    [equipment.longsword]
    name = "Longsword"
    weapon_category = "martial"
    is_proficient.type = "accumulator"
    is_proficient.base = "0"
    """)

    File.write!(Path.join(dir, "module.toml"), """
    [module]
    name = "Test System"
    slug = "test_system"
    version = "0.0.1"

    [[concept_type]]
    id = "class"
    name = "Class"

    [[concept_type]]
    id = "equipment"
    name = "Equipment"

    [[metadata_contributions]]
    from_type = "class"
    from_field = "weapon_proficiencies"
    to_type = "equipment"
    to_field = "is_proficient"
    value = 1
    label_filters = [
      {label = "Simple Weapons", filter_field = "weapon_category", filter_value = "simple"}
    ]
    """)
  end

  # Writes a minimal class+equipment system with empty label_filters to test
  # the name-based fallback matching path.
  defp write_name_match_contribution_system(dir) do
    File.mkdir_p!(Path.join([dir, "concepts", "class"]))
    File.mkdir_p!(Path.join([dir, "concepts", "equipment"]))

    File.write!(Path.join([dir, "concepts", "class", "classes.toml"]), """
    [class.rogue]
    name = "Rogue"
    weapon_proficiencies = ["Rapier"]
    """)

    File.write!(Path.join([dir, "concepts", "equipment", "weapons.toml"]), """
    [equipment.rapier]
    name = "Rapier"
    is_proficient.type = "accumulator"
    is_proficient.base = "0"

    [equipment.longsword]
    name = "Longsword"
    is_proficient.type = "accumulator"
    is_proficient.base = "0"
    """)

    File.write!(Path.join(dir, "module.toml"), """
    [module]
    name = "Test System"
    slug = "test_system"
    version = "0.0.1"

    [[concept_type]]
    id = "class"
    name = "Class"

    [[concept_type]]
    id = "equipment"
    name = "Equipment"

    [[metadata_contributions]]
    from_type = "class"
    from_field = "weapon_proficiencies"
    to_type = "equipment"
    to_field = "is_proficient"
    value = 1
    label_filters = []
    """)
  end

  # Writes a single concept TOML file to a fresh tmp system and returns the
  # captured log output from loading it. Used by warning-assertion tests that
  # exercise a single concept in isolation.
  defp capture_load_with_concept(type_id, filename, toml) do
    with_tmp_system([type_id], fn dir ->
      File.mkdir_p!(Path.join(dir, "concepts/#{type_id}"))
      File.write!(Path.join(dir, "concepts/#{type_id}/#{filename}.toml"), toml)
      capture_log(fn -> Loader.load!(dir) end)
    end)
  end

  # --- Metadata key validation ---

  test "dnd_5e_srd loads with no unknown metadata key warnings" do
    log = capture_log(fn -> Loader.load!(dnd_path()) end)

    assert log == "",
           "Unexpected metadata key warnings when loading dnd_5e_srd:\n#{log}"
  end

  test "unknown top-level metadata key produces a warning" do
    log =
      capture_load_with_concept("ability", "strength", """
      [ability.strength]
      name = "Strength"
      bogus_field = "this should warn"
      """)

    assert log =~ ~s(Unknown metadata key "bogus_field" on 1 "ability" concept)
    assert log =~ "strength"
    assert log =~ "custom_metadata_keys"
  end

  test "structural vocabulary keys do not produce warnings" do
    log =
      capture_load_with_concept("ability", "strength", """
      [ability.strength]
      name = "Strength"
      level = 1
      requires = []
      """)

    refute log =~ "Unknown metadata key"
  end

  test "metadata_contributions from_field keys do not produce warnings" do
    log =
      with_tmp_system(["class", "equipment"], fn dir ->
        File.write!(Path.join(dir, "module.toml"), """
        [module]
        name = "Test System"
        slug = "test_system"
        version = "0.0.1"

        [[concept_type]]
        id = "class"
        name = "Class"

        [[concept_type]]
        id = "equipment"
        name = "Equipment"

        [[metadata_contributions]]
        from_type = "class"
        from_field = "weapon_proficiencies"
        to_type = "equipment"
        to_field = "is_proficient"
        value = 1
        label_filters = []
        """)

        File.mkdir_p!(Path.join(dir, "concepts/class"))

        File.write!(Path.join(dir, "concepts/class/fighter.toml"), """
        [class.fighter]
        name = "Fighter"
        weapon_proficiencies = ["Longsword"]
        """)

        capture_log(fn -> Loader.load!(dir) end)
      end)

    refute log =~ ~s("weapon_proficiencies")
  end

  test "custom_metadata_keys declared in module.toml suppress warnings" do
    log =
      with_tmp_system(fn dir ->
        File.write!(Path.join(dir, "module.toml"), """
        [module]
        name = "Test System"
        slug = "test_system"
        version = "0.0.1"
        custom_metadata_keys = ["my_custom_field"]

        [[concept_type]]
        id = "ability"
        name = "Ability"
        """)

        File.mkdir_p!(Path.join(dir, "concepts/ability"))

        File.write!(Path.join(dir, "concepts/ability/strength.toml"), """
        [ability.strength]
        name = "Strength"
        my_custom_field = "intentional domain key"
        """)

        capture_log(fn -> Loader.load!(dir) end)
      end)

    refute log =~ "Unknown metadata key"
  end

  # --- Required node field validation ---

  test "generated node with no method and no default rolling method produces a warning" do
    log =
      capture_load_with_concept("ability", "strength", """
      [ability.strength]
      name = "Strength"
      base_score.type = "generated"
      """)

    assert log =~ ~s(Node "base_score" on "ability" concept "strength")
    assert log =~ ~s(no rolling method declares default = true)
  end

  test "generated node with no method is fine when a default rolling method exists" do
    log =
      with_tmp_system(["ability", "rolling_method"], fn dir ->
        File.mkdir_p!(Path.join(dir, "concepts/ability"))

        File.write!(Path.join(dir, "concepts/ability/strength.toml"), """
        [rolling_method.standard_array]
        name = "Standard"
        dice = "4d6"
        drop = "lowest"
        default = true

        [ability.strength]
        name = "Strength"
        base_score.type = "generated"
        """)

        capture_log(fn -> Loader.load!(dir) end)
      end)

    assert log == ""
  end

  test "generated node referencing an unknown rolling method produces a warning" do
    log =
      capture_load_with_concept("ability", "strength", """
      [ability.strength]
      name = "Strength"
      base_score.type = "generated"
      base_score.method = "nonexistent"
      """)

    assert log =~ ~s(references unknown rolling method "nonexistent")
  end

  test "unsupported drop value on a rolling method produces a warning" do
    log =
      capture_load_with_concept("rolling_method", "weird", """
      [rolling_method.weird]
      name = "Weird"
      dice = "4d6"
      drop = "highest"
      """)

    assert log =~ ~s(unsupported drop value "highest")
    assert log =~ ~s(only "lowest" is supported)
  end

  test "multiple default rolling methods produce an ambiguity warning" do
    log =
      capture_load_with_concept("rolling_method", "methods", """
      [rolling_method.first]
      name = "First"
      dice = "4d6"
      default = true

      [rolling_method.second]
      name = "Second"
      dice = "3d6"
      default = true
      """)

    assert log =~ "Multiple rolling methods declare default = true"
    assert log =~ "first, second"
  end

  test "mapping node missing input and steps produces warnings" do
    log =
      capture_load_with_concept("ability", "level", """
      [ability.level]
      name = "Level"
      rank.type = "mapping"
      """)

    assert log =~ ~s(has type :mapping but is missing required field "input")
    assert log =~ ~s(has type :mapping but is missing required field "steps")
  end

  test "mapping steps parse dice notation outputs" do
    {log, data} =
      load_and_capture("class", "monk", """
      [class.monk]
      name = "Monk"
      martial_arts.type = "mapping"
      martial_arts.input = "5"
      martial_arts.steps = [[1, "1d4"], [5, "d6"], [11, 8]]
      """)

    assert log == ""

    assert %Node{steps: [[1, %Dice{terms: [{1, 4}]}], [5, %Dice{terms: [{1, 6}]}], [11, 8]]} =
             data.nodes[{"class", "monk", "martial_arts"}]
  end

  test "mapping steps warn on string outputs that aren't dice notation" do
    {log, data} =
      load_and_capture("class", "monk", """
      [class.monk]
      name = "Monk"
      martial_arts.type = "mapping"
      martial_arts.input = "5"
      martial_arts.steps = [[1, "one d four"]]
      """)

    assert log =~ ~s(mapping step output "one d four", which is not a number or dice notation)
    assert %Node{steps: [[1, "one d four"]]} = data.nodes[{"class", "monk", "martial_arts"}]
  end

  test "roll definitions warn unless they declare exactly one valid dice source" do
    cases = [
      {~s(dice = "1d20"\ndice_field = "damage"), ~s(declares both "dice" and "dice_field")},
      {"", ~s(declares neither "dice" nor "dice_field")},
      {~s(dice = "lots"), ~s(has invalid dice notation: "lots")}
    ]

    for {dice_keys, expected_warning} <- cases do
      {log, _data} =
        load_and_capture("roll", "attack", """
        [roll.attack]
        target_type = "skill"
        #{dice_keys}
        """)

      assert log =~ expected_warning
    end
  end

  test "well-formed roll definitions load without warnings" do
    for dice_keys <- [~s(dice = "1d20+1"), ~s(dice_field = "damage")] do
      {log, _data} =
        load_and_capture("roll", "attack", """
        [roll.attack]
        target_type = "skill"
        #{dice_keys}
        """)

      assert log == ""
    end
  end

  test "rolling method missing dice produces a warning" do
    log =
      capture_load_with_concept("rolling_method", "broken", """
      [rolling_method.broken]
      name = "Broken Method"
      drop = "lowest"
      """)

    assert log =~ ~s(Rolling method "broken" is missing required field "dice")
  end

  test "warnings group by key and type — one warning per (key, type_id) pair" do
    log =
      with_tmp_system(fn dir ->
        File.mkdir_p!(Path.join(dir, "concepts/ability"))

        File.write!(Path.join(dir, "concepts/ability/attrs.toml"), """
        [ability.strength]
        name = "Strength"
        bogus = true

        [ability.dexterity]
        name = "Dexterity"
        bogus = true
        """)

        capture_log(fn -> Loader.load!(dir) end)
      end)

    occurrences = log |> String.split("\n") |> Enum.count(&String.contains?(&1, ~s("bogus")))
    assert occurrences == 1, "Expected one grouped warning for 'bogus', got #{occurrences}"
    assert log =~ "2 \"ability\" concepts"
  end

  # --- Config error surfacing ---

  # Loads a tmp system containing a single concept file and returns
  # {captured_log, loaded_data} so tests can assert on both.
  defp load_and_capture(type_id, filename, toml) do
    with_tmp_system([type_id], fn dir ->
      File.mkdir_p!(Path.join(dir, "concepts/#{type_id}"))
      File.write!(Path.join(dir, "concepts/#{type_id}/#{filename}.toml"), toml)

      log =
        capture_log(fn ->
          send(self(), {:loaded, Loader.load!(dir)})
        end)

      assert_received {:loaded, data}
      {log, data}
    end)
  end

  test "malformed contributes entries warn and are skipped" do
    malformed_cases = [
      # unparseable target (missing quotes around the concept id)
      {~s|[{target = "ability(dexterity).total_score", value = 2}]|, "unparseable target"},
      # trailing content after the ref — a target must be exactly one ref
      {~s|[{target = "ability('dexterity').total_score + 1", value = 2}]|, "unparseable target"},
      # entry missing the required "value" key
      {~s|[{target = "ability('dexterity').total_score"}]|, ~s{missing required key(s)}}
    ]

    for {contributes, expected_warning} <- malformed_cases do
      {log, data} =
        load_and_capture("ability", "strength", """
        [ability.strength]
        name = "Strength"
        contributes = #{contributes}
        """)

      assert data.effects == [], "expected no effects for contributes = #{contributes}"
      assert log =~ expected_warning
    end
  end

  test "unrecognized node type warns and skips the node instead of crashing" do
    {log, data} =
      load_and_capture("ability", "strength", """
      [ability.strength]
      name = "Strength"
      score.type = "formual"
      """)

    refute Map.has_key?(data.nodes, {"ability", "strength", "score"})
    assert log =~ ~s(unrecognized type "formual")
    assert log =~ "Node skipped"
  end

  test "malformed inventory_rules.toml propagates an error instead of an empty default" do
    with_tmp_system(fn dir ->
      File.write!(Path.join(dir, "inventory_rules.toml"), "this is [not valid toml")
      assert {:error, {:inventory_rules_error, _}} = Loader.load(dir)
    end)
  end

  test "malformed character_building.toml propagates an error" do
    with_tmp_system(fn dir ->
      File.write!(Path.join(dir, "character_building.toml"), "this is [not valid toml")
      assert {:error, {:character_building_error, _}} = Loader.load(dir)
    end)
  end

  test "scalar metadata_contributions from_field value is treated as a single-element list" do
    data =
      with_tmp_system(["class", "equipment"], fn dir ->
        File.write!(Path.join(dir, "module.toml"), """
        [module]
        name = "Test System"
        slug = "test_system"
        version = "0.0.1"

        [[concept_type]]
        id = "class"
        name = "Class"

        [[concept_type]]
        id = "equipment"
        name = "Equipment"

        [[metadata_contributions]]
        from_type = "class"
        from_field = "weapon_proficiencies"
        to_type = "equipment"
        to_field = "is_proficient"
        value = 1
        label_filters = []
        """)

        File.mkdir_p!(Path.join(dir, "concepts/class"))
        File.mkdir_p!(Path.join(dir, "concepts/equipment"))

        File.write!(Path.join(dir, "concepts/class/fighter.toml"), """
        [class.fighter]
        name = "Fighter"
        weapon_proficiencies = "Longsword"
        """)

        File.write!(Path.join(dir, "concepts/equipment/longsword.toml"), """
        [equipment.longsword]
        name = "Longsword"
        """)

        Loader.load!(dir)
      end)

    assert [effect] = data.effects
    assert effect.target == {"equipment", "longsword", "is_proficient"}
  end
end
