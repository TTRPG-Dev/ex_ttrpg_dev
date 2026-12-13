defmodule ExTTRPGDev.RuleSystem.ResourceHookRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.{Graph, Loader}
  alias ExTTRPGDevTest.DeathSavesFixture

  @resources "concepts/resources.toml"
  @failures_hook """
  [[resource.death_save_failures.on_depleted]]
  apply = {type = "condition", id = "dead"}
  """

  defp build_with(from, to) do
    {:ok, data} = DeathSavesFixture.load_with(@resources, from, to)
    Graph.build(data)
  end

  # Replaces the failures resource's hook entry with `entry`.
  defp build_with_failures_hook(entry),
    do: build_with(@failures_hook, "[[resource.death_save_failures.on_depleted]]\n" <> entry)

  defp hook_error(entry) do
    assert {:error, {:invalid_resource, message}} = build_with_failures_hook(entry)
    message
  end

  test "the fixture's hooks are valid" do
    {:ok, data} = Loader.load(DeathSavesFixture.path())
    assert {:ok, _} = Graph.build(data)
  end

  describe "entries" do
    test "need at least one of apply, remove, reset, spend" do
      assert hook_error(~s|when = "true"\n|) =~
               "resource('death_save_failures').on_depleted[1] needs at least one of"
    end

    test "may not have unknown keys" do
      assert hook_error(~s|apply = {type = "condition", id = "dead"}\nheal = 1\n|) =~
               "has unknown keys: heal"
    end

    test "must be in a list" do
      assert {:error, {:invalid_resource, message}} =
               build_with(@failures_hook, ~s|on_depleted = "dead"\n|)

      assert message =~ "on_depleted must be a list"
    end
  end

  describe "when" do
    test "may read overflow" do
      assert {:ok, _} =
               build_with_failures_hook(
                 ~s|when = "overflow > 0"\napply = {type = "condition", id = "dead"}\n|
               )
    end

    test "must parse" do
      assert hook_error(~s|when = "overflow >"\napply = {type = "condition", id = "dead"}\n|) =~
               "on_depleted[1].when"
    end

    test "must read nodes that exist" do
      assert {:error, {:undefined_ref, message}} =
               build_with_failures_hook(
                 ~s|when = "resource('mana').current == 0"\nreset = ["hit_points"]\n|
               )

      assert message =~ "resource('mana').current"
    end

    test "overflow outside a hook's when fails the load" do
      assert {:error, {:invalid_resource, message}} =
               build_with(
                 ~s|recovers_on = ["long_rest"]|,
                 ~s|recovers_on = [{event = "long_rest", amount = "overflow"}]|
               )

      assert message =~ ~s|bare identifier "overflow"|
    end
  end

  describe "apply and remove" do
    test "apply must name a declared concept" do
      assert hook_error(~s|apply = {type = "condition", id = "petrified"}\n|) =~
               "condition('petrified'), which isn't a declared concept"
    end

    test "apply must name an appliable type" do
      assert hook_error(~s|apply = {type = "resource", id = "hit_points"}\n|) =~
               "appliable_concept_types"
    end

    test "remove must name declared concepts" do
      assert hook_error(~s|remove = [{type = "condition", id = "petrified"}]\n|) =~
               "condition('petrified'), which isn't a declared concept"
    end

    test "remove must name appliable types" do
      assert hook_error(~s|remove = [{type = "ability", id = "constitution"}]\n|) =~
               "appliable_concept_types"
    end
  end

  describe "reset and spend" do
    test "reset must name declared resources" do
      assert hook_error(~s|reset = ["mana"]\n|) =~
               ~s|names "mana", which isn't a declared resource|
    end

    test "spend must name a declared resource" do
      assert hook_error(~s|spend = {resource = "mana", amount = 1}\n|) =~
               ~s|names "mana", which isn't a declared resource|
    end

    test "spend's amount must be a positive integer" do
      assert hook_error(~s|spend = {resource = "hit_points", amount = 0}\n|) =~
               "amount must be a positive integer"
    end
  end

  describe "cycles" do
    test "hooks that trigger each other fail the load" do
      # Healing resets the failures; replenished failures would heal.
      assert {:error, {:invalid_resource, message}} =
               build_with(@failures_hook, """
               [[resource.death_save_failures.on_replenished]]
               reset = ["hit_points"]
               """)

      assert message =~ "cycle"
      assert message =~ "resource('death_save_failures').on_replenished"
      assert message =~ "resource('hit_points').on_replenished"
    end

    test "a hook that triggers itself fails the load" do
      assert hook_error(~s|spend = {resource = "death_save_failures", amount = 1}\n|) =~
               "resource('death_save_failures').on_depleted"
    end

    test "a depleting hook leading to a replenishing one isn't a cycle" do
      # Failures running out reset hit points, which resets the failures:
      # that replenishes them, which runs no hook.
      assert {:ok, _} = build_with_failures_hook(~s|reset = ["hit_points"]\n|)
    end
  end
end
