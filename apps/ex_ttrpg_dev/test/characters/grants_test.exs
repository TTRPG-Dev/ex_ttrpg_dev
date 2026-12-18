defmodule ExTTRPGDev.Characters.GrantsTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Decision, LapsedGrants}
  alias ExTTRPGDevTest.GrantsFixture

  setup_all do
    %{system: GrantsFixture.system!()}
  end

  defp resolved(system, character), do: elem(Characters.resolved_state!(system, character), 1)

  defp attack_bonus(system, character),
    do: resolved(system, character)[{"character_trait", "attack_bonus", "bonus"}]

  defp speed(system, character),
    do: resolved(system, character)[{"character_trait", "speed", "feet"}]

  defp features(system, character) do
    for {"feature", id} <- Characters.active_concepts(system, character),
        into: MapSet.new(),
        do: id
  end

  # The barbarian at `level`, levelled up in its first class.
  defp barbarian(level), do: GrantsFixture.character("barbarian", xp: (level - 1) * 100)

  defp fighter(level, opts \\ []),
    do: GrantsFixture.character("fighter", Keyword.put(opts, :xp, (level - 1) * 100))

  defp style_answer(style),
    do: %Decision{scope: {"feature", "fighting_style"}, choice: "style", selection: style}

  defp focus_answer,
    do: %Decision{scope: {"feature", "battle_focus"}, choice: "skill", selection: "athletics"}

  describe "active_concepts/2" do
    test "includes granted concepts whose when holds", %{system: system} do
      assert features(system, barbarian(1)) == MapSet.new(~w(rage unarmored_defense))

      assert features(system, barbarian(3)) ==
               MapSet.new(~w(rage unarmored_defense fast_movement))
    end

    test "a grant without when holds while its source is active", %{system: system} do
      assert "unarmored_defense" in features(system, barbarian(1))
      refute "unarmored_defense" in features(system, fighter(4))
    end

    test "grants nest: a granted concept's own grants apply while it holds", %{system: system} do
      refute "feral_instinct" in features(system, barbarian(3))
      assert "feral_instinct" in features(system, barbarian(4))
    end

    test "a granted concept's chosen concepts are active while the grant holds",
         %{system: system} do
      character = fighter(2, decisions: [style_answer("archery")])
      assert {"fighting_style", "archery"} in Characters.active_concepts(system, character)

      # Hand-built: answered, though the grant doesn't hold yet.
      character = fighter(1, decisions: [style_answer("archery")])
      refute {"fighting_style", "archery"} in Characters.active_concepts(system, character)
    end

    test "active_concepts/3 reads the given resolved nodes", %{system: system} do
      character = barbarian(3)

      assert Characters.active_concepts(system, character, resolved(system, character)) ==
               Characters.active_concepts(system, character)
    end

    test "the decisions-only walk sees no grants", %{system: system} do
      assert Characters.active_concepts(barbarian(3).decisions, system.concept_metadata) ==
               MapSet.new([{"class", "barbarian"}])
    end
  end

  describe "effects of granted concepts" do
    test "apply exactly while the grant holds", %{system: system} do
      assert speed(system, barbarian(2)) == 30
      assert speed(system, barbarian(3)) == 40
      assert attack_bonus(system, barbarian(3)) == 2
      assert attack_bonus(system, barbarian(4)) == 3
    end

    test "a granted concept's answered choices contribute only while it holds",
         %{system: system} do
      assert attack_bonus(system, fighter(2, decisions: [style_answer("archery")])) == 2
      assert attack_bonus(system, fighter(1, decisions: [style_answer("archery")])) == 0
    end

    test "grants of a class taken by multiclassing read that class's level",
         %{system: system} do
      character = GrantsFixture.character("fighter", xp: 100, level_classes: ["barbarian"])

      assert features(system, character) == MapSet.new(~w(rage unarmored_defense))
    end
  end

  describe "pending_choices/3" do
    test "lists a granted concept's choices once the grant holds", %{system: system} do
      pending = fn character ->
        {:ok, %{choices: choices}} =
          Characters.pending_choices(system, character, resolved(system, character))

        for %{scope_type: "feature", scope_id: id, id: choice} <- choices, do: {id, choice}
      end

      assert pending.(fighter(1)) == []
      assert pending.(fighter(2)) == [{"fighting_style", "style"}]
      assert pending.(fighter(2, decisions: [style_answer("defense")])) == []
    end

    test "random resolution answers them", %{system: system} do
      {:ok, character, _resolutions} = Characters.random_resolve_all(system, fighter(2))

      assert [%Decision{selection: style}] =
               Enum.filter(character.decisions, &(&1.scope == {"feature", "fighting_style"}))

      assert style in ~w(archery defense)
    end
  end

  describe "a character that doesn't evaluate" do
    test "has no grant that holds, rather than raising", %{system: system} do
      character = %{fighter(2, decisions: [style_answer("archery")]) | generated_values: %{}}

      assert Characters.active_concepts(system, character) == MapSet.new([{"class", "fighter"}])
      refute Characters.has_concept?(system, character, {"feature", "fighting_style"})
    end

    test "keeps its answers", %{system: system} do
      character = %{fighter(2, decisions: [style_answer("archery")]) | generated_values: %{}}
      assert LapsedGrants.prune(system, character) == character
    end
  end

  describe "random_character!/1" do
    test "answers the choices of concepts granted at creation" do
      {:ok, data} =
        GrantsFixture.load_modified(fn dir ->
          GrantsFixture.replace_in(
            dir,
            "concepts/classes.toml",
            ~s|when = "class('fighter').level >= 2"|,
            ~s|when = "class('fighter').level >= 1"|
          )
        end)

      system = GrantsFixture.build_system!(data)

      fighters =
        1..30
        |> Enum.map(fn _ -> Characters.random_character!(system) end)
        |> Enum.filter(
          &(%Decision{scope: nil, choice: "class", selection: "fighter"} in &1.decisions)
        )

      assert fighters != []

      for character <- fighters do
        assert [%Decision{selection: style}] =
                 Enum.filter(character.decisions, &(&1.scope == {"feature", "fighting_style"}))

        assert style in ~w(archery defense)
      end
    end
  end

  describe "has_concept?/3" do
    test "held_concepts/3 holds what it's true for, from the resolved nodes",
         %{system: system} do
      character = fighter(2, decisions: [style_answer("archery")])
      held = Characters.held_concepts(system, character, resolved(system, character))

      assert held ==
               MapSet.new([
                 {"class", "fighter"},
                 {"feature", "fighting_style"},
                 {"fighting_style", "archery"}
               ])

      assert Enum.all?(held, &Characters.has_concept?(system, character, &1))
    end

    test "holds a granted concept only while its grant holds", %{system: system} do
      refute Characters.has_concept?(system, fighter(1), {"feature", "fighting_style"})
      assert Characters.has_concept?(system, fighter(2), {"feature", "fighting_style"})
    end
  end

  describe "a grant that stops holding" do
    test "deletes the answers under the granted concept", %{system: system} do
      {:ok, character} = Characters.apply_concept(system, barbarian(1), "condition", "raging")
      assert "battle_focus" in features(system, character)

      character = %{character | decisions: character.decisions ++ [focus_answer()]}
      assert resolved(system, character)[{"skill", "athletics", "proficiency"}] == 1

      {:ok, character} = Characters.remove_concept(system, character, "condition", "raging")

      refute focus_answer() in character.decisions
      assert resolved(system, character)[{"skill", "athletics", "proficiency"}] == 0
    end

    test "deletes the answers under what the granted concept's choices selected",
         %{system: system} do
      # Hand-built, as a grant that held once and no longer does leaves it.
      under_archery = %Decision{scope: {"fighting_style", "archery"}, choice: "x", selection: "y"}
      character = fighter(1, decisions: [style_answer("archery"), under_archery])

      {:ok, character} = Characters.auto_resolve_pending(system, character)

      refute style_answer("archery") in character.decisions
      refute under_archery in character.decisions
    end

    test "keeps the answers under a concept also picked through a progression",
         %{system: system} do
      pick = %Decision{
        scope: {"character_progression", "bonus_feature"},
        choice: "choice_1",
        selection: "battle_focus"
      }

      {:ok, character} = Characters.apply_concept(system, barbarian(1), "condition", "raging")
      character = %{character | decisions: character.decisions ++ [pick, focus_answer()]}

      {:ok, character} = Characters.remove_concept(system, character, "condition", "raging")
      {:ok, character} = Characters.auto_resolve_pending(system, character)

      assert focus_answer() in character.decisions
      # The pick's answer counts with the pick, though Battle Focus isn't granted.
      assert resolved(system, character)[{"skill", "athletics", "proficiency"}] == 1
    end

    test "keeps the answers while the grant holds", %{system: system} do
      character = fighter(2, decisions: [style_answer("archery")])
      assert {:ok, %{decisions: decisions}} = Characters.auto_resolve_pending(system, character)
      assert decisions == character.decisions
    end
  end
end
