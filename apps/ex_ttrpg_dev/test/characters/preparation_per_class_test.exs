defmodule ExTTRPGDevTest.Characters.PreparationPerClass do
  # A multiclassed caster prepares each class's spells separately (#222),
  # against the SRD's own classes and spells.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, InventoryItem}
  alias ExTTRPGDev.RuleSystems

  setup_all do
    {:ok, system: RuleSystems.load_system!("dnd_5e_srd")}
  end

  # A character of `first` class who then took `later` levels, with every
  # ability at 14 so each multiclass prerequisite is met, and its pending
  # choice slots computed.
  defp character(system, first, later, extra_decisions \\ []) do
    decisions =
      [
        %Decision{scope: nil, choice: "class", selection: first},
        %Decision{scope: nil, choice: "race", selection: "human"},
        %Decision{scope: nil, choice: "background", selection: "acolyte"}
      ] ++ extra_decisions

    character = Character.gen_character!(system, decisions)

    character = %{
      character
      | generated_values: Map.new(character.generated_values, &{elem(&1, 0), 14})
    }

    character =
      Enum.reduce(later, character, fn class, acc ->
        {:ok, leveled} = Characters.level_up(system, acc, class: class)
        leveled
      end)

    {:ok, %{slots: slots}} = Characters.compute_pending_choice_slots(system, character)
    %{character | pending_choice_slots: slots}
  end

  defp learn(character, system, progression, spells) do
    Enum.reduce(spells, character, fn spell, acc ->
      {:ok, learned} = Characters.resolve_progression_choice(system, acc, progression, spell)
      learned
    end)
  end

  defp spells(character, id) do
    for %InventoryItem{concept_type: "spell", concept_id: ^id} = item <- character.inventory,
        do: {item.source, item.fields["prepared"]}
  end

  defp states(system, character) do
    {:ok, states} = Characters.preparation_state(system, character, "spell")
    Map.new(states, &{elem(&1.concept, 1), &1})
  end

  describe "preparation_state/3" do
    test "has a state per spellcasting class, each up to its own spell level", %{system: system} do
      character =
        character(system, "cleric", ~w(wizard wizard wizard), [
          %Decision{scope: {"class", "cleric"}, choice: "subclass", selection: "life_domain"}
        ])

      %{"cleric" => cleric, "wizard" => wizard} = states(system, character)

      assert cleric.mode == "prepared"
      assert wizard.mode == "prepared"
      assert cleric.cap != wizard.cap

      levels = &Enum.map(&1, fn id -> system.concept_metadata[{"spell", id}]["spell_level"] end)
      # A Cleric 1 prepares 1st-level cleric spells only.
      assert cleric.eligible != []
      assert Enum.uniq(levels.(cleric.eligible)) == [1]

      # The Life Domain's spells are the cleric's, not the wizard's.
      assert "bless" in cleric.always_prepared
      assert wizard.always_prepared == []
    end

    test "lists as prepared only the items each class owns", %{system: system} do
      character =
        system |> character("wizard", ~w(bard)) |> learn(system, "bard_spells", ~w(healing_word))

      %{"bard" => bard, "wizard" => wizard} = states(system, character)

      assert "healing_word" in bard.prepared
      refute "healing_word" in wizard.prepared
    end
  end

  describe "activate/5" do
    test "a character with two preparing classes names which it prepares for", %{system: system} do
      character = character(system, "cleric", ~w(wizard))

      assert {:error, {:preparation_class_required, ["cleric", "wizard"]}} =
               Characters.activate(system, character, "spell", ["bless"])

      assert {:error, {:not_a_preparation_class, "fighter"}} =
               Characters.activate(system, character, "spell", ["bless"], class: "fighter")
    end

    test "naming a class that doesn't prepare is refused", %{system: system} do
      character = character(system, "wizard", ~w(bard))

      assert {:error, {:mode_not_prepared, "all"}} =
               Characters.activate(system, character, "spell", [], class: "bard")
    end

    test "a bard who took wizard levels prepares wizard spells", %{system: system} do
      character =
        system
        |> character("bard", ~w(wizard))
        |> learn(system, "wizard_spells", ~w(magic_missile shield))

      assert spells(character, "magic_missile") == [{{"class", "wizard"}, false}]

      assert {:ok, prepared} = Characters.activate(system, character, "spell", ["magic_missile"])
      assert spells(prepared, "magic_missile") == [{{"class", "wizard"}, true}]
      assert spells(prepared, "shield") == [{{"class", "wizard"}, false}]
    end

    test "preparing as one class leaves another class's copy of a spell alone", %{system: system} do
      character =
        system
        |> character("wizard", ~w(wizard bard))
        |> learn(system, "bard_spells", ~w(charm_person))
        |> learn(system, "wizard_spells", ~w(charm_person magic_missile))

      bard_copy = {{"class", "bard"}, true}

      {:ok, prepared} = Characters.activate(system, character, "spell", ["magic_missile"])
      assert bard_copy in spells(prepared, "charm_person")
      assert {{"class", "wizard"}, false} in spells(prepared, "charm_person")

      {:ok, prepared} = Characters.activate(system, prepared, "spell", ["charm_person"])

      assert Enum.sort(spells(prepared, "charm_person")) == [
               bard_copy,
               {{"class", "wizard"}, true}
             ]
    end

    test "a class preparing from its list adds items of its own, and replaces only those",
         %{system: system} do
      character = character(system, "cleric", ~w(wizard))

      {:ok, wizard_copy} =
        InventoryItem.new("spell", "detect_magic", system.inventory_rules, %{"prepared" => true})

      character = %{
        character
        | inventory: character.inventory ++ [%{wizard_copy | source: {"class", "wizard"}}]
      }

      {:ok, prepared} =
        Characters.activate(system, character, "spell", ["detect_magic"], class: "cleric")

      assert Enum.sort(spells(prepared, "detect_magic")) ==
               [{{"class", "cleric"}, true}, {{"class", "wizard"}, true}]

      {:ok, unprepared} = Characters.activate(system, prepared, "spell", [], class: "cleric")
      assert spells(unprepared, "detect_magic") == [{{"class", "wizard"}, true}]
    end
  end
end
