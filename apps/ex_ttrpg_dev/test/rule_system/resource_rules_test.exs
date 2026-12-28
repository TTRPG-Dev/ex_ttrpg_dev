defmodule ExTTRPGDev.RuleSystem.ResourceRulesTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias ExTTRPGDev.RuleSystem.{Graph, Loader, ResourceRules}
  alias ExTTRPGDevTest.ResourcesFixture

  # Loads the fixture with `from` replaced by `to` in its resources file,
  # and builds the graph.
  defp build_with(from, to) do
    {:ok, data} =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(dir, "concepts/resources.toml", from, to)
      end)

    Graph.build(data)
  end

  defp build_core_with(from, to) do
    {:ok, data} =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(dir, "concepts/core.toml", from, to)
      end)

    Graph.build(data)
  end

  test "the fixture's resources, events and actions are valid" do
    {:ok, data} = Loader.load(ResourcesFixture.path())
    assert {:ok, _} = Graph.build(data)
  end

  describe "resources" do
    test "recovers_on must name declared events" do
      assert {:error, {:invalid_resource, message}} =
               build_with(~s|recovers_on = ["long_rest"]|, ~s|recovers_on = ["nap"]|)

      assert message =~ ~s|resource('hit_points').recovers_on names "nap"|
    end

    test "recovers_on must be a list" do
      assert {:error, {:invalid_resource, message}} =
               build_with(~s|recovers_on = ["long_rest"]|, ~s|recovers_on = "long_rest"|)

      assert message =~ "must be a list"
    end

    test "a partial recovery's event must be declared" do
      assert {:error, {:invalid_resource, _}} =
               build_with(~s|{event = "long_rest", amount|, ~s|{event = "nap", amount|)
    end

    test "a partial recovery's amount must parse" do
      assert {:error, {:invalid_resource, message}} =
               build_with(
                 ~s|amount = "max(1, floor(resource('hit_dice').max / 2))"|,
                 ~s|amount = "max(1,"|
               )

      assert message =~ "resource('hit_dice').recovers_on amount"
    end

    test "a partial recovery's amount may only read nodes that exist" do
      assert {:error, {:undefined_ref, message}} =
               build_with(
                 ~s|amount = "max(1, floor(resource('hit_dice').max / 2))"|,
                 ~s|amount = "resource('mana').max"|
               )

      assert message =~ "resource('mana').max"
    end

    test "a partial recovery's amount may be an integer" do
      assert {:ok, _} =
               build_with(
                 ~s|amount = "max(1, floor(resource('hit_dice').max / 2))"|,
                 "amount = 1"
               )
    end

    test "a recovery entry with other keys is rejected" do
      assert {:error, {:invalid_resource, message}} =
               build_with(
                 ~s|{event = "long_rest", amount|,
                 ~s|{event = "long_rest", when = "x", amount|
               )

      assert message =~ "{event, amount}"
    end

    test "depletes_on must name declared events" do
      assert {:error, {:invalid_resource, message}} =
               build_with(
                 "recovers_on = [\"short_rest\", \"long_rest\"]\n",
                 "depletes_on = [\"nap\"]\nrecovers_on = [\"short_rest\", \"long_rest\"]\n"
               )

      assert message =~ ~s|resource('second_wind').depletes_on names "nap"|
    end

    test "depletes_on must be a list" do
      assert {:error, {:invalid_resource, message}} =
               build_with(
                 "recovers_on = [\"short_rest\", \"long_rest\"]\n",
                 "depletes_on = \"long_rest\"\nrecovers_on = [\"short_rest\", \"long_rest\"]\n"
               )

      assert message =~ "resource('second_wind').depletes_on must be a list"
    end

    test "temporary_expires_on needs a temporary pool" do
      assert {:error, {:invalid_resource, message}} =
               build_with(
                 "recovers_on = [\"short_rest\", \"long_rest\"]\n",
                 "recovers_on = [\"short_rest\", \"long_rest\"]\ntemporary_expires_on = [\"long_rest\"]\n"
               )

      assert message =~ "resource('second_wind').temporary_expires_on"
      assert message =~ "temporary = true"
    end

    test "temporary_expires_on must name declared events" do
      assert {:error, {:invalid_resource, _}} =
               build_with(
                 ~s|temporary_expires_on = ["long_rest"]|,
                 ~s|temporary_expires_on = ["nap"]|
               )
    end
  end

  describe "events" do
    test "requires must parse" do
      assert {:error, {:invalid_event, message}} =
               build_with(
                 ~s|requires = "resource('hit_points').current >= 1"|,
                 ~s|requires = ">= 1"|
               )

      assert message =~ "event('long_rest').requires"
    end

    test "requires may only read nodes that exist" do
      assert {:error, {:undefined_ref, _}} =
               build_with(
                 ~s|requires = "resource('hit_points').current >= 1"|,
                 ~s|requires = "resource('mana').current >= 1"|
               )
    end

    test "requires must be a formula string" do
      assert {:error, {:invalid_event, message}} =
               build_with(
                 ~s|requires = "resource('hit_points').current >= 1"|,
                 ~s|requires = [{node = "x", min = 1}]|
               )

      assert message =~ "must be a formula string"
    end
  end

  describe "resource actions" do
    test "spends must name a declared resource" do
      assert {:error, {:invalid_resource_action, message}} =
               build_with(
                 ~s|spends = {resource = "hit_dice", amount = 1}|,
                 ~s|spends = {resource = "mana", amount = 1}|
               )

      assert message =~ ~s|resource_action('spend_hit_die').spends.resource names "mana"|
    end

    test "spends must be a positive integer amount" do
      for amount <- ["0", "1.5", ~s|"1"|] do
        assert {:error, {:invalid_resource_action, message}} =
                 build_with(
                   ~s|spends = {resource = "hit_dice", amount = 1}|,
                   ~s|spends = {resource = "hit_dice", amount = #{amount}}|
                 )

        assert message =~ "must be a positive integer"
      end
    end

    test "spends is required" do
      assert {:error, {:invalid_resource_action, message}} =
               build_with(~s|spends = {resource = "hit_dice", amount = 1}\n|, "")

      assert message =~ "resource_action('spend_hit_die').spends must be a table"
    end

    test "restores must name a declared resource" do
      assert {:error, {:invalid_resource_action, _}} =
               build_with(
                 ~s|restores = {resource = "hit_points", amount = "dice(1, 10) + ability|,
                 ~s|restores = {resource = "mana", amount = "dice(1, 10) + ability|
               )
    end

    test "restores may add to a temporary pool only on a resource with one" do
      restores =
        ~s|restores = {resource = "hit_points", amount = "dice(1, 10) + ability('constitution').modifier"}|

      assert {:ok, _} =
               build_with(
                 restores,
                 ~s|restores = {resource = "hit_points", amount = 1, temporary = true}|
               )

      assert {:ok, _} =
               build_with(
                 restores,
                 ~s|restores = {resource = "hit_points", amount = 1, temporary = false}|
               )

      assert {:error, {:invalid_resource_action, message}} =
               build_with(
                 restores,
                 ~s|restores = {resource = "hit_dice", amount = 1, temporary = true}|
               )

      assert message =~
               "resource_action('spend_hit_die').restores.temporary is true, but " <>
                 "resource('hit_dice') has no temporary pool"
    end

    test "restores' temporary must be true or false" do
      assert {:error, {:invalid_resource_action, message}} =
               build_with(
                 ~s|restores = {resource = "hit_points", amount = "dice(1, 10) + ability('constitution').modifier"}|,
                 ~s|restores = {resource = "hit_points", amount = 1, temporary = "yes"}|
               )

      assert message =~ "restores.temporary must be true or false"
    end

    test "restores' amount may only read nodes that exist" do
      assert {:error, {:undefined_ref, message}} =
               build_with(
                 "ability('constitution').modifier",
                 "ability('wisdom').modifier"
               )

      assert message =~ "resource_action('spend_hit_die').restores.amount"
    end

    test "restores' amount may be an integer" do
      assert {:ok, _} =
               build_with(
                 ~s|amount = "dice(1, 10) + ability('constitution').modifier"|,
                 "amount = 5"
               )
    end

    test "a table under an action key is the action's, even with a type key" do
      # Read as a node definition, the table would vanish from the metadata
      # with only a node-type warning, and the action would lose its restores.
      assert {:error, {:invalid_resource_action, message}} =
               build_with(
                 ~s|restores = {resource = "hit_points", amount = "dice(1, 10) + ability|,
                 ~s|restores = {type = "accumulator", resource = "hit_points", amount = "dice(1, 10) + ability|
               )

      assert message =~ "resource_action('spend_hit_die').restores must be a table"
    end

    test "during must name declared events" do
      assert {:error, {:invalid_resource_action, message}} =
               build_with(~s|during = ["short_rest"]|, ~s|during = ["nap"]|)

      assert message =~ "resource_action('spend_hit_die').during"
    end

    test "during must be a list" do
      assert {:error, {:invalid_resource_action, _}} =
               build_with(~s|during = ["short_rest"]|, ~s|during = "short_rest"|)
    end
  end

  describe "contributes on resources, events and actions" do
    for {header, tag} <- [
          {"[resource.second_wind]", :invalid_resource},
          {"[event.short_rest]", :invalid_event},
          {"[resource_action.second_wind]", :invalid_resource_action}
        ] do
      @header header
      @tag_name tag

      test "#{header} with contributes fails the load" do
        contributes =
          "contributes = [{target = \"character_trait('max_hit_points').points\", value = 1}]"

        assert {:error, {@tag_name, message}} =
                 build_with(@header <> "\n", @header <> "\n" <> contributes <> "\n")

        assert message =~ "contributes would never apply"
      end
    end
  end

  describe "contributions to synthesized resource nodes" do
    for field <- ~w(max used current temporary) do
      @field field

      test "a contributes entry targeting #{field} fails the load" do
        assert {:error, {:resource_field_contribution, message}} =
                 build_core_with(
                   "[character_trait.max_hit_points]\n",
                   "[character_trait.max_hit_points]\n" <>
                     "contributes = [{target = \"resource('hit_points').#{@field}\", value = 5}]\n"
                 )

        assert message =~
                 "character_trait('max_hit_points') contributes to resource('hit_points').#{@field}"
      end
    end

    test "contributing to a node the max reads is allowed" do
      assert {:ok, _} =
               build_core_with(
                 "[character_trait.character_level]\n",
                 "[character_trait.character_level]\n" <>
                   "contributes = [{target = \"character_trait('max_hit_points').points\", value = 5}]\n"
               )
    end

    test "a choice contributing to a synthesized field fails the load" do
      assert {:error, {:resource_field_contribution, message}} =
               build_core_with(
                 "[character_trait.max_hit_points]\n",
                 "[character_trait.max_hit_points]\n" <>
                   "choices.boost = {type = \"resource\", contributes_field = \"used\", " <>
                   "contributes_value = 1}\n"
               )

      assert message =~ "character_trait('max_hit_points').choices.boost"
    end
  end

  describe "unrounded division" do
    test "in a recovery amount warns" do
      log =
        capture_log(fn ->
          assert {:ok, _} =
                   build_with(
                     "max(1, floor(resource('hit_dice').max / 2))",
                     "max(1, resource('hit_dice').max / 2)"
                   )
        end)

      assert log =~ "resource('hit_dice').recovers_on long_rest amount divides outside floor"
    end

    test "in a restored amount warns" do
      log =
        capture_log(fn ->
          build_with(
            "dice(1, 10) + character_trait('character_level').level",
            "dice(1, 10) + character_trait('character_level').level / 2"
          )
        end)

      assert log =~ "resource_action('second_wind').restores.amount divides outside floor"
    end

    test "in a max warns" do
      log =
        capture_log(fn ->
          build_with(
            "max = \"character_trait('character_level').level\"",
            "max = \"character_trait('character_level').level / 2\""
          )
        end)

      assert log =~ "resource('hit_dice').max divides outside floor"
    end

    test "rounded division doesn't warn" do
      log = capture_log(fn -> Graph.build(elem(Loader.load(ResourcesFixture.path()), 1)) end)

      refute log =~ "divides outside floor"
    end
  end

  describe "readers" do
    setup do
      {:ok, data} = Loader.load(ResourcesFixture.path())
      {:ok, meta: data.concept_metadata}
    end

    test "recoveries/1 reads bare events as full recoveries", %{meta: meta} do
      assert ResourceRules.recoveries(meta[{"resource", "second_wind"}]) ==
               [{"short_rest", :full}, {"long_rest", :full}]

      assert [{"long_rest", "max(1, " <> _}] =
               ResourceRules.recoveries(meta[{"resource", "hit_dice"}])

      assert ResourceRules.recoveries(%{}) == []
    end

    test "action/1 parses spends, restores and during", %{meta: meta} do
      assert %{
               spends: {"hit_dice", 1},
               restores: {"hit_points", "dice(1, 10) + " <> _},
               during: ["short_rest"]
             } = ResourceRules.action(meta[{"resource_action", "spend_hit_die"}])

      assert %{during: nil} = ResourceRules.action(meta[{"resource_action", "second_wind"}])
    end
  end
end
