defmodule ExTTRPGDev.RuleSystem.RolledActionRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDevTest.DeathSavesFixture

  @resources "concepts/resources.toml"
  @roll ~s|roll = "1d20"|
  @fallback ~s|{when = "true",       spend = {resource = "death_save_failures", amount = 1}}|

  defp build_with(from, to) do
    {:ok, data} = DeathSavesFixture.load_with(@resources, from, to)
    Graph.build(data)
  end

  defp action_error(from, to) do
    assert {:error, {:invalid_resource_action, message}} = build_with(from, to)
    message
  end

  # Replaces the fallback outcome with `outcome`.
  defp outcome_error(outcome), do: action_error(@fallback, outcome)

  describe "shape" do
    test "an action may not both exchange and roll" do
      assert action_error(@roll, @roll <> ~s|\nspends = {resource = "hit_points", amount = 1}|) =~
               "declares both an exchange (spends, restores, applies) and a roll"
    end

    test "an action needs one or the other" do
      assert {:error, {:invalid_resource_action, message}} =
               DeathSavesFixture.load_with(@resources, "[resource_action.death_save]", """
               [resource_action.nothing]
               name = "Nothing"

               [resource_action.death_save]\
               """)
               |> then(fn {:ok, data} -> Graph.build(data) end)

      assert message =~
               "resource_action('nothing') needs spends (an exchange) or roll and outcomes"
    end

    test "roll needs outcomes" do
      assert action_error("outcomes = [", "unused = [") =~ "outcomes is required with roll"
    end

    test "outcomes need roll" do
      assert action_error(@roll, "") =~ "roll is required with outcomes"
    end
  end

  describe "roll" do
    test "may be a formula producing dice" do
      assert {:ok, _} = build_with(@roll, ~s|roll = "dice(1, 20) + 2"|)
    end

    test "must parse" do
      assert action_error(@roll, ~s|roll = "1d20 +"|) =~ "death_save').roll"
    end
  end

  describe "outcomes" do
    test "must be a non-empty list" do
      assert action_error(
               ~s|outcomes = [                                  # first match wins|,
               ~s|outcomes = []\nignored = [|
             ) =~ "outcomes must be a non-empty list"
    end

    test "need a when" do
      assert outcome_error(~s|{spend = {resource = "death_save_failures", amount = 1}}|) =~
               "outcomes[4].when is required"
    end

    test "may not have unknown keys" do
      assert outcome_error(~s|{when = "true", heal = 1}|) =~ "outcomes[4] has unknown keys: heal"
    end

    test "when may read roll, which nothing else may" do
      assert outcome_error(~s|{when = "roll >"}|) =~ "outcomes[4].when"

      assert action_error(
               ~s|available_when = "resource('hit_points').current == 0"|,
               ~s|available_when = "roll == 0"|
             ) =~ ~s|bare identifier "roll"|
    end

    test "spend must name a declared resource and a positive amount" do
      assert outcome_error(~s|{when = "true", spend = {resource = "mana", amount = 1}}|) =~
               ~s|names "mana"|

      assert outcome_error(
               ~s|{when = "true", spend = {resource = "death_save_failures", amount = 0}}|
             ) =~ "amount must be a positive integer"
    end

    test "restore must name a declared resource and a valid amount" do
      assert outcome_error(~s|{when = "true", restore = {resource = "mana", amount = 1}}|) =~
               ~s|names "mana"|

      assert outcome_error(
               ~s|{when = "true", restore = {resource = "hit_points", amount = "1 +"}}|
             ) =~
               "outcomes[4].restore.amount"
    end
  end

  describe "available_when" do
    test "must parse" do
      assert action_error(
               ~s|available_when = "resource('hit_points').current == 0"|,
               ~s|available_when = "resource('hit_points').current =="|
             ) =~ "available_when"
    end

    test "must read nodes that exist" do
      assert {:error, {:undefined_ref, message}} =
               build_with(
                 ~s|available_when = "resource('hit_points').current == 0"|,
                 ~s|available_when = "resource('mana').current == 0"|
               )

      assert message =~ "resource('mana').current"
    end
  end
end
