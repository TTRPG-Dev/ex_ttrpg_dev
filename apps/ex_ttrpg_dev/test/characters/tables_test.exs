defmodule ExTTRPGDevTest.Characters.Tables do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDevTest.TablesFixture, as: Fixture

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  @bonds [
    "I owe my life to the priest who took me in.",
    "Everything I do is for the common people.",
    "I will protect the temple where I served.",
    "I seek to preserve a sacred text."
  ]

  describe "roll_table/2" do
    test "returns the roll and the entry it lands on", %{system: system} do
      for _ <- 1..20 do
        assert {:ok, %{roll: roll, entry: {:text, text}}} = Characters.roll_table(system, "bond")
        assert roll in 1..4
        assert text == Enum.at(@bonds, roll - 1)
      end
    end

    test "a concept entry comes back as the concept", %{system: system} do
      results =
        for _ <- 1..40 do
          {:ok, %{entry: entry}} = Characters.roll_table(system, "boon")
          entry
        end

      assert Enum.uniq(results) -- [{:concept, "feat", "lucky"}, {:text, "Nothing happens."}] ==
               []
    end

    test "an unknown table is an error", %{system: system} do
      assert Characters.roll_table(system, "trinket") == {:error, {:unknown_table, "trinket"}}
    end
  end

  describe "table_rows/2" do
    test "lists every entry with the roll that lands on it", %{system: system} do
      assert {:ok, rows} = Characters.table_rows(system, "bond")

      assert rows ==
               Enum.with_index(@bonds, 1)
               |> Enum.map(fn {t, n} -> %{roll: n, entry: {:text, t}} end)
    end

    test "an unknown table is an error", %{system: system} do
      assert Characters.table_rows(system, "trinket") == {:error, {:unknown_table, "trinket"}}
    end
  end

  defp acolyte(decisions \\ []) do
    %Character{
      name: "Test",
      generated_values: %{{"ability", "strength", "score"} => 10},
      decisions: [%Decision{scope: nil, choice: "background", selection: "acolyte"} | decisions],
      metadata: %Metadata{slug: "test", rule_system: "tables_test", rule_system_version: "0.0.1"}
    }
  end

  @acolyte {"background", "acolyte"}

  describe "resolve_table_choice/5" do
    test "rolling records the entry's text", %{system: system} do
      assert {:ok, character, %{roll: roll, entry: {:text, text}}} =
               Characters.resolve_table_choice(system, acolyte(), @acolyte, "bond", :roll)

      assert text == Enum.at(@bonds, roll - 1)

      assert List.last(character.decisions) ==
               %Decision{scope: @acolyte, choice: "bond", selection: nil, text: text}
    end

    test "picking takes the entry the roll lands on", %{system: system} do
      assert {:ok, character, %{roll: 3, entry: {:text, text}}} =
               Characters.resolve_table_choice(system, acolyte(), @acolyte, "bond", {:pick, 3})

      assert text == "I will protect the temple where I served."
      assert List.last(character.decisions).text == text
    end

    test "picking a roll the table doesn't have is an error", %{system: system} do
      assert Characters.resolve_table_choice(system, acolyte(), @acolyte, "bond", {:pick, 5}) ==
               {:error, {:no_table_entry, "bond", 5}}
    end

    test "a player's own text is recorded, trimmed, when allowed", %{system: system} do
      assert {:ok, character, %{roll: nil, entry: {:text, "My sister is my world."}}} =
               Characters.resolve_table_choice(
                 system,
                 acolyte(),
                 @acolyte,
                 "bond",
                 {:text, "  My sister is my world.\n"}
               )

      assert List.last(character.decisions).text == "My sister is my world."
    end

    test "own text is refused when the choice doesn't allow it", %{system: system} do
      assert Characters.resolve_table_choice(system, acolyte(), @acolyte, "boon", {:text, "x"}) ==
               {:error, :custom_text_not_allowed}
    end

    test "blank text is refused", %{system: system} do
      assert Characters.resolve_table_choice(system, acolyte(), @acolyte, "bond", {:text, " "}) ==
               {:error, :blank_text}
    end

    test "a concept entry is selected, and the concept becomes active", %{system: system} do
      assert {:ok, character, %{roll: 1, entry: {:concept, "feat", "lucky"}}} =
               Characters.resolve_table_choice(system, acolyte(), @acolyte, "boon", {:pick, 1})

      assert List.last(character.decisions) ==
               %Decision{scope: @acolyte, choice: "boon", selection: "lucky"}

      assert MapSet.member?(Characters.active_concepts(system, character), {"feat", "lucky"})

      {_effects, resolved} = Characters.resolved_state!(system, character)
      assert resolved[{"ability", "strength", "total"}] == 11
    end

    test "a text answer activates nothing", %{system: system} do
      {:ok, character, _} =
        Characters.resolve_table_choice(system, acolyte(), @acolyte, "boon", {:pick, 2})

      assert Characters.active_concepts(system, character) == MapSet.new([@acolyte])
    end

    test "a choice is answered once", %{system: system} do
      {:ok, character, _} =
        Characters.resolve_table_choice(system, acolyte(), @acolyte, "bond", :roll)

      assert Characters.resolve_table_choice(system, character, @acolyte, "bond", :roll) ==
               {:error, {:choice_already_made, "bond"}}
    end

    test "answers a choice of a concept taken through a progression", %{system: system} do
      character =
        acolyte([
          %Decision{
            scope: {"character_progression", "feat_pick"},
            choice: "choice_1",
            selection: "storied"
          }
        ])

      assert {:ok, character, _} =
               Characters.resolve_table_choice(
                 system,
                 character,
                 {"feat", "storied"},
                 "bond",
                 :roll
               )

      {_effects, resolved} = Characters.resolved_state!(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)
      refute Enum.any?(choices, &(&1[:scope_type] == "feat"))
    end

    test "a concept picked twice answers its choice twice", %{system: system} do
      picks =
        for n <- 1..2 do
          %Decision{
            scope: {"character_progression", "feat_pick"},
            choice: "choice_#{n}",
            selection: "storied"
          }
        end

      scope = {"feat", "storied"}

      {:ok, character, _} =
        Characters.resolve_table_choice(system, acolyte(picks), scope, "bond", :roll)

      {:ok, character, _} =
        Characters.resolve_table_choice(system, character, scope, "bond", :roll)

      assert Characters.resolve_table_choice(system, character, scope, "bond", :roll) ==
               {:error, {:choice_already_made, "bond"}}

      {_effects, resolved} = Characters.resolved_state!(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)
      refute Enum.any?(choices, &(&1[:scope_type] == "feat"))
    end

    test "a choice of a concept the character doesn't have is refused", %{system: system} do
      character = %{acolyte() | decisions: []}

      assert Characters.resolve_table_choice(system, character, @acolyte, "bond", :roll) ==
               {:error, {:concept_not_held, @acolyte}}

      assert Characters.resolve_table_choice(
               system,
               acolyte(),
               {"feat", "storied"},
               "bond",
               :roll
             ) ==
               {:error, {:concept_not_held, {"feat", "storied"}}}
    end

    test "an unknown choice is an error", %{system: system} do
      assert Characters.resolve_table_choice(system, acolyte(), @acolyte, "ideal", :roll) ==
               {:error, {:unknown_choice, @acolyte, "ideal"}}
    end

    test "a malformed answer is an error", %{system: system} do
      assert Characters.resolve_table_choice(system, acolyte(), @acolyte, "bond", {:pick, "3"}) ==
               {:error, {:invalid_answer, {:pick, "3"}}}
    end
  end

  test "a choice that isn't a table choice is refused", %{system: system} do
    system =
      put_in(system.concept_metadata[{"background", "acolyte"}]["choices"]["oath"], %{
        "type" => "feat",
        "options" => ["lucky"]
      })

    assert Characters.resolve_table_choice(system, acolyte(), @acolyte, "oath", :roll) ==
             {:error, {:not_a_table_choice, "oath"}}
  end

  test "a table choice has no concept options", %{system: system} do
    choice_def = Characters.fetch_choice_def!(system, @acolyte, "bond")
    assert Characters.sub_choice_options(system, choice_def) == []
    assert Characters.valid_sub_choices(system, @acolyte, choice_def, acolyte()) == {:ok, []}
  end

  test "a root concept's unanswered choices are pending, once each", %{system: system} do
    pending = fn character ->
      {_effects, resolved} = Characters.resolved_state!(system, character)
      {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)
      for %{scope_type: type, scope_id: id, id: choice} <- choices, do: {type, id, choice}
    end

    assert pending.(acolyte()) == [
             {"background", "acolyte", "bond"},
             {"background", "acolyte", "boon"}
           ]

    bond = %Decision{scope: @acolyte, choice: "bond", text: "Mine"}
    assert pending.(acolyte([bond])) == [{"background", "acolyte", "boon"}]
  end

  test "a pending table sub-choice names its table", %{system: system} do
    character =
      acolyte([
        %Decision{
          scope: {"character_progression", "feat_pick"},
          choice: "choice_1",
          selection: "storied"
        }
      ])

    {_effects, resolved} = Characters.resolved_state!(system, character)
    {:ok, %{choices: choices}} = Characters.pending_choices(system, character, resolved)

    assert %{
             id: "bond",
             scope_type: "feat",
             scope_id: "storied",
             options: [],
             table: "bond",
             allow_custom_text: false
           } = Enum.find(choices, &(&1[:scope_type] == "feat"))
  end
end

defmodule ExTTRPGDevTest.Characters.RandomTables do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision, Metadata}
  alias ExTTRPGDevTest.TablesFixture, as: Fixture

  setup_all do
    {:ok, system: Fixture.system!()}
  end

  test "random_decisions/1 rolls a background's table choices", %{system: system} do
    for _ <- 1..20 do
      decisions = Characters.random_decisions(system)
      bond = Enum.find(decisions, &(&1.choice == "bond"))
      boon = Enum.find(decisions, &(&1.choice == "boon"))

      assert %Decision{scope: {"background", "acolyte"}, selection: nil, text: text} = bond
      assert is_binary(text)

      case boon do
        %Decision{selection: "lucky", text: nil} -> :ok
        %Decision{selection: nil, text: "Nothing happens."} -> :ok
      end
    end
  end

  test "random_resolve_all/2 rolls a pending table sub-choice", %{system: system} do
    character = %Character{
      name: "Test",
      generated_values: %{{"ability", "strength", "score"} => 10},
      decisions: [
        %Decision{scope: nil, choice: "background", selection: "acolyte"},
        %Decision{
          scope: {"character_progression", "feat_pick"},
          choice: "choice_1",
          selection: "storied"
        }
      ],
      metadata: %Metadata{slug: "test", rule_system: "tables_test", rule_system_version: "0.0.1"}
    }

    {:ok, updated, resolutions} = Characters.random_resolve_all(system, character)

    assert %Decision{scope: {"feat", "storied"}, choice: "bond", selection: nil, text: text} =
             Enum.find(updated.decisions, &(&1.scope == {"feat", "storied"}))

    assert %{name: "bond", concept_type: nil, selection_id: nil} =
             Enum.find(resolutions, &(&1[:text] == text))

    # The acolyte's own choices, a root concept's, are pending and answered too.
    assert Enum.count(updated.decisions, &(&1.scope == {"background", "acolyte"})) == 2

    {:ok, auto_resolved} = Characters.auto_resolve_pending(system, character)

    assert Enum.any?(
             auto_resolved.decisions,
             &(&1.scope == {"feat", "storied"} and is_binary(&1.text))
           )
  end

  test "random_resolve_all/2 leaves a table choice it can't roll pending", %{system: system} do
    # The choice still names the table, so it's pending, but rolling fails.
    system = %{system | concept_metadata: Map.delete(system.concept_metadata, {"table", "bond"})}

    character = %Character{
      name: "Test",
      generated_values: %{{"ability", "strength", "score"} => 10},
      decisions: [
        %Decision{
          scope: {"character_progression", "feat_pick"},
          choice: "choice_1",
          selection: "storied"
        }
      ],
      metadata: %Metadata{slug: "test", rule_system: "tables_test", rule_system_version: "0.0.1"}
    }

    assert Characters.random_resolve_all(system, character) == {:ok, character, []}
    assert Characters.auto_resolve_pending(system, character) == {:ok, character}
  end
end
