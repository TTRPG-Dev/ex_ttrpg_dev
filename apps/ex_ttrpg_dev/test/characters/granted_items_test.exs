defmodule ExTTRPGDevTest.Characters.GrantedItems do
  # A grant of an inventory type's concept gives the character an item of
  # it while the grant holds (#316).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Effects, GrantedItems, InventoryItem}
  alias ExTTRPGDevTest.GrantsFixture

  # The grants fixture with a spell inventory type, and a fighter who's
  # granted hellish_rebuke from level 3. The spell contributes, to show
  # it applies as a carried item rather than also as an active concept.
  setup_all do
    {:ok, data} =
      GrantsFixture.load_modified(fn dir ->
        File.write!(
          Path.join(dir, "module.toml"),
          File.read!(Path.join(dir, "module.toml")) <>
            ~s|\n[[concept_type]]\nid = "spell"\nname = "Spell"\n|
        )

        File.write!(Path.join(dir, "inventory_rules.toml"), """
        [inventory_type.spell]
        activation_field = "prepared"

        [inventory_type.spell.schema.prepared]
        type    = "boolean"
        default = false
        """)

        File.write!(Path.join(dir, "concepts/spells.toml"), """
        [spell.hellish_rebuke]
        name = "Hellish Rebuke"
        contributes = [{target = "character_trait('attack_bonus').bonus", value = 5}]

        [spell.darkness]
        name = "Darkness"
        """)

        GrantsFixture.replace_in(
          dir,
          "concepts/classes.toml",
          ~s|grants = [{type = "feature", id = "fighting_style", when = "class('fighter').level >= 2"}]|,
          ~s|grants = [{type = "feature", id = "fighting_style", when = "class('fighter').level >= 2"}, | <>
            ~s|{type = "spell", id = "hellish_rebuke", when = "class('fighter').level >= 3"}]|
        )

        # The barbarian is granted darkness from the start.
        GrantsFixture.replace_in(
          dir,
          "concepts/classes.toml",
          ~s|  {type = "feature", id = "unarmored_defense"},|,
          ~s|  {type = "feature", id = "unarmored_defense"},\n  {type = "spell", id = "darkness"},|
        )
      end)

    {:ok, system: GrantsFixture.build_system!(data)}
  end

  defp granted(character) do
    for %InventoryItem{concept_id: "hellish_rebuke"} = item <- character.inventory,
        do: {item.source, item.fields}
  end

  test "an item is carried from the level its grant starts holding", %{system: system} do
    assert granted(GrantedItems.sync(system, GrantsFixture.character("fighter", xp: 100))) == []

    assert granted(GrantedItems.sync(system, GrantsFixture.character("fighter", xp: 200))) ==
             [{{"class", "fighter"}, %{"prepared" => false}}]
  end

  test "a granted item is carried, not active: its contributions apply once, as an item's",
       %{system: system} do
    character = GrantedItems.sync(system, GrantsFixture.character("fighter", xp: 200))

    refute {"spell", "hellish_rebuke"} in Effects.active_concepts(system, character)
    {_effects, resolved} = Characters.resolved_state!(system, character)
    assert resolved[{"character_trait", "attack_bonus", "bonus"}] == 5
  end

  test "an item is removed when its grant lapses, and comes back fresh", %{system: system} do
    character = GrantedItems.sync(system, GrantsFixture.character("fighter", xp: 200))
    [item] = Enum.filter(character.inventory, &(&1.concept_id == "hellish_rebuke"))
    prepared = %{item | fields: %{"prepared" => true}}
    character = %{character | inventory: [prepared]}

    drained = GrantedItems.sync(system, %{character | effects: []})
    assert granted(drained) == []

    regained = GrantedItems.sync(system, %{drained | effects: character.effects})
    assert granted(regained) == [{{"class", "fighter"}, %{"prepared" => false}}]
  end

  test "syncing twice adds nothing more, and leaves the same concept from elsewhere alone",
       %{system: system} do
    {:ok, own} = InventoryItem.new("spell", "hellish_rebuke", system.inventory_rules)
    character = %{GrantsFixture.character("fighter", xp: 200) | inventory: [own]}

    once = GrantedItems.sync(system, character)
    assert GrantedItems.sync(system, once) == once

    assert Enum.sort(granted(once)) == [
             {nil, %{"prepared" => false}},
             {{"class", "fighter"}, %{"prepared" => false}}
           ]

    assert granted(GrantedItems.sync(system, %{once | effects: []})) == [
             {nil, %{"prepared" => false}}
           ]
  end

  test "a copy from the same source that came another way is never the grant's",
       %{system: system} do
    {:ok, learned} = InventoryItem.new("spell", "hellish_rebuke", system.inventory_rules)
    learned = %{learned | source: {"class", "fighter"}}
    character = %{GrantsFixture.character("fighter", xp: 100) | inventory: [learned]}

    # The grant doesn't hold at level 2: the learned copy stays.
    assert GrantedItems.sync(system, character).inventory == [learned]

    # It holds at level 3: the grant adds its own copy beside it.
    held =
      GrantedItems.sync(system, %{
        character
        | effects: GrantsFixture.character("fighter", xp: 200).effects
      })

    assert Enum.map(held.inventory, & &1.granted) == [false, true]
  end

  test "a character created with a grant that holds has its item from the start",
       %{system: system} do
    darkness? = fn character -> Enum.any?(character.inventory, &(&1.concept_id == "darkness")) end

    barbarians =
      Stream.repeatedly(fn -> Characters.random_character!(system) end)
      |> Stream.filter(&({"class", "barbarian"} in Effects.active_concepts(system, &1)))
      |> Enum.take(1)

    assert [barbarian] = barbarians
    assert darkness?.(barbarian)
  end

  test "every change to a character keeps granted items in step", %{system: system} do
    character = GrantsFixture.character("fighter", xp: 200)
    assert granted(character) == []

    {:ok, changed} = Characters.add_item(system, character, "spell", "darkness")
    assert granted(changed) == [{{"class", "fighter"}, %{"prepared" => false}}]
  end
end
