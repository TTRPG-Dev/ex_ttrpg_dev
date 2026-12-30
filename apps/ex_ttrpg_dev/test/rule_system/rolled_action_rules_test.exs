defmodule ExTTRPGDev.RuleSystem.RolledActionRulesTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDevTest.DeathSavesFixture

  @resources "concepts/resources.toml"
  @roll ~s|roll = "1d20"|
  @fallback ~s|{when = "true",       spend = {resource = "death_save_failures", amount = 1}}|

  # The fixture's death save outcomes, whole, so a test can replace them.
  @outcomes File.read!(Path.join(DeathSavesFixture.path(), @resources))
            |> String.split("outcomes = [", parts: 2)
            |> List.last()
            |> String.split("\n]\n", parts: 2)
            |> List.first()
            |> then(&("outcomes = [" <> &1 <> "\n]\n"))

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
      assert action_error(@outcomes, "") =~ "outcomes is required with roll"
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

    test "may make one of the system's rolls for a concept of its target type" do
      assert {:ok, _} = build_with(@roll, ~s|roll = {id = "saving_throw", target = "death"}|)
    end

    test "a made roll must name a declared roll" do
      assert action_error(@roll, ~s|roll = {id = "death_roll", target = "death"}|) =~
               ~s|death_save').roll.id: no roll "death_roll" is defined|
    end

    test "a made roll's target must be one of its target type's concepts" do
      assert action_error(@roll, ~s|roll = {id = "saving_throw", target = "constitution"}|) =~
               "roll \"saving_throw\" targets saving_throw concepts, " <>
                 "and saving_throw('constitution') is not one"
    end

    # The fixture's death_saving_throw makes the saving throw roll, which
    # reads `modifier`.
    test "a made roll's target must have the fields the roll reads" do
      {:ok, data} =
        DeathSavesFixture.load_with(
          "concepts/saving_throws.toml",
          ~s|modifier.type = "accumulator"\nmodifier.base = "0"|,
          ~s|bonus.type = "accumulator"\nbonus.base = "0"|
        )

      assert {:error, {:invalid_resource_action, message}} = Graph.build(data)

      assert message =~
               ~s|roll "saving_throw" reads saving_throw('death').modifier, which isn't defined|
    end

    @save_dice_schema """
    [fields.save_dice]
    type = "list"
    of = {type = "table", fields = {dice = {type = "dice"}, type = {type = "string"}}}
    """

    # A dice_field may name the target's metadata (typed entries such as a
    # weapon's damages) instead of a node.
    test "a made roll's dice_field may be the target's metadata" do
      dice_from = fn death_fields ->
        DeathSavesFixture.load_with_files(
          "concepts/saving_throws.toml",
          [
            {~s|dice = "1d20"\ntarget_type|, ~s|dice_field = "save_dice"\ntarget_type|},
            {~s|name = "Death"\n|, ~s|name = "Death"\n#{death_fields}|}
          ],
          %{"schemas/saving_throw.toml" => @save_dice_schema}
        )
      end

      {:ok, data} = dice_from.(~s|save_dice = [{dice = "1d20", type = "luck"}]\n|)
      assert {:ok, _} = Graph.build(data)

      {:ok, data} = dice_from.("")
      assert {:error, {:invalid_resource_action, message}} = Graph.build(data)

      assert message =~
               ~s|roll "saving_throw" reads saving_throw('death').save_dice, which isn't defined|
    end

    # The roll is checked before the action that makes it (#347), so a
    # broken roll is reported as itself, not as the action's target.
    test "a broken made roll is reported as the roll's error" do
      {:ok, data} =
        DeathSavesFixture.load_with(
          "concepts/saving_throws.toml",
          ~s|target_type = "saving_throw"\n|,
          ""
        )

      assert {:error, {:invalid_roll, message}} = Graph.build(data)
      assert message =~ ~s|roll "saving_throw" needs a target_type|
    end

    test "a made roll needs id and target, and nothing else" do
      assert action_error(@roll, ~s|roll = {id = "saving_throw"}|) =~ "needs id and target"

      assert action_error(
               @roll,
               ~s|roll = {id = "saving_throw", target = "death", dice = "1d20"}|
             ) =~ "death_save').roll has unknown keys: dice"
    end
  end

  describe "outcomes" do
    test "must be a non-empty list" do
      assert action_error(@outcomes, "outcomes = []\n") =~ "outcomes must be a non-empty list"
    end

    test "need a when" do
      assert outcome_error(~s|{spend = {resource = "death_save_failures", amount = 1}}|) =~
               "outcomes[4].when is required"
    end

    test "may not have unknown keys" do
      assert outcome_error(~s|{when = "true", heal = 1}|) =~ "outcomes[4] has unknown keys: heal"
    end

    test "when may read roll and total, which nothing else may" do
      assert outcome_error(~s|{when = "roll >"}|) =~ "outcomes[4].when"
      assert {:ok, _} = build_with(@fallback, ~s|{when = "total >= 10 and roll < 20"}|)

      for variable <- ["roll", "total"] do
        assert action_error(
                 ~s|available_when = "resource('hit_points').current == 0"|,
                 ~s|available_when = "#{variable} == 0"|
               ) =~ ~s|bare identifier "#{variable}"|
      end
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
