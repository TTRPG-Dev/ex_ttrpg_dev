defmodule ExTTRPGDev.Characters.EvaluationFailedTest do
  # Table-time changes to a character that can't be evaluated (here, one
  # saved before its system rolled a score) return
  # `{:error, {:evaluation_failed, reason}}` instead of raising.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.RuleSystem.Loader
  alias ExTTRPGDevTest.{ClassLevelsFixture, DeathSavesFixture}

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
        metadata: %ExTTRPGDev.Characters.Metadata{slug: "test", rule_system: "attunement_test"}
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
