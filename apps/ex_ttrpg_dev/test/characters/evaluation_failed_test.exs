defmodule ExTTRPGDev.Characters.EvaluationFailedTest do
  # Functions given a character that can't be evaluated (here, one saved
  # before its system rolled a score) return
  # `{:error, {:evaluation_failed, reason}}` instead of raising.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.{ClassLevelsFixture, DeathSavesFixture, GrantsFixture}

  defp failed(score), do: {:error, {:evaluation_failed, {:missing_generated_value, score}}}

  describe "in a system with resource hooks" do
    setup do
      %{
        system: DeathSavesFixture.system!(),
        character: DeathSavesFixture.character(generated_values: %{})
      }
    end

    @constitution {"ability", "constitution", "score"}

    test "resolved_state/2, and resolved_state!/2 raises", %{
      system: system,
      character: character
    } do
      assert Characters.resolved_state(system, character) == failed(@constitution)

      assert_raise RuntimeError, ~r/Evaluation failed/, fn ->
        Characters.resolved_state!(system, character)
      end

      evaluable = DeathSavesFixture.character()

      assert Characters.resolved_state(system, evaluable) ==
               {:ok, Characters.resolved_state!(system, evaluable)}
    end

    test "resources/2", %{system: system, character: character} do
      assert Characters.resources(system, character) == failed(@constitution)
    end

    test "trigger_event/3", %{system: system, character: character} do
      assert Characters.trigger_event(system, character, "long_rest") == failed(@constitution)
    end

    test "perform/4", %{system: system, character: character} do
      assert Characters.perform(system, character, "death_save") == failed(@constitution)
    end

    test "spend/5 and restore/4", %{system: system, character: character} do
      assert Characters.spend(system, character, "hit_points", 1) == failed(@constitution)
      assert Characters.restore(system, character, "hit_points", 1) == failed(@constitution)
    end
  end

  describe "in a system with levels" do
    setup do
      character = %{GrantsFixture.character("barbarian") | generated_values: %{}}
      %{system: GrantsFixture.system!(), character: character}
    end

    @strength {"ability", "strength", "score"}

    test "compute_pending_choice_slots/2", %{system: system, character: character} do
      assert Characters.compute_pending_choice_slots(system, character) == failed(@strength)
    end

    test "auto_resolve_pending/2 and random_resolve_all/2", %{
      system: system,
      character: character
    } do
      assert Characters.auto_resolve_pending(system, character) == failed(@strength)
      assert Characters.random_resolve_all(system, character) == failed(@strength)
    end

    test "class_levels/2", %{system: system, character: character} do
      assert Characters.class_levels(system, character) == failed(@strength)
    end

    test "resolve_progression_choice/5", %{system: system, character: character} do
      assert Characters.resolve_progression_choice(system, character, "bonus_feature", "rage") ==
               failed(@strength)
    end

    test "level_up/3 and apply_award/4", %{system: system, character: character} do
      assert Characters.level_up(system, character) == failed(@strength)
      # A new class evaluates the character for multiclass prerequisites.
      assert Characters.level_up(system, character, class: "fighter") == failed(@strength)

      assert Characters.apply_award(system, character, "experience_points", 100) ==
               failed(@strength)
    end
  end

  describe "in a system with kept resources" do
    # The attunement fixture (a `keeps = "current"` resource), with a
    # condition to apply and a time unit to pass.
    setup do
      dir =
        Path.join(System.tmp_dir!(), "ex_ttrpg_eval_#{System.unique_integer([:positive])}")

      File.cp_r!(Path.expand("../fixtures/attunement", __DIR__), dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      module = Path.join(dir, "module.toml")

      File.write!(
        module,
        String.replace(
          File.read!(module),
          ~s(version = "0.0.1"\n),
          ~s(version = "0.0.1"\nappliable_concept_types = ["condition"]\n)
        ) <>
          """

          [[concept_type]]
          id = "condition"
          name = "Condition"

          [[concept_type]]
          id = "time_unit"
          name = "Time Unit"
          """
      )

      File.write!(Path.join(dir, "concepts/extra.toml"), """
      [condition.dazed]
      name = "Dazed"

      [time_unit.second]
      name = "Second"
      """)

      system = ClassLevelsFixture.build_system!(Loader.load!(dir))

      character = %ExTTRPGDev.Characters.Character{
        name: "Test",
        generated_values: %{},
        decisions: [
          %ExTTRPGDev.Characters.Decision{scope: nil, choice: "background", selection: "sage"}
        ],
        metadata: %ExTTRPGDev.Characters.Metadata{
          slug: "test",
          rule_system: "attunement_test",
          rule_system_version: "0.0.1"
        }
      }

      %{system: system, character: character}
    end

    @wisdom {"ability", "wisdom", "score"}

    test "apply_concept/5", %{system: system, character: character} do
      assert Characters.apply_concept(system, character, "condition", "dazed") == failed(@wisdom)
    end

    test "pass_time/4", %{system: system, character: character} do
      assert Characters.pass_time(system, character, 1, "second") == failed(@wisdom)
    end
  end
end
