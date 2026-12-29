defmodule ExTTRPGDevTest.Characters.UnlimitedResources do
  # A resource with no limit while its `unlimited_when` holds (#362).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.RuleSystem.Graph
  alias ExTTRPGDevTest.ResourcesFixture

  # Rages: 2, unlimited from 3rd level. Running out of them costs the
  # Second Wind, so a hook that ran would show.
  @rages """
  [resource.rages]
  name = "Rages"
  max = 2
  unlimited_when = "character_trait('character_level').level >= 3"
  recovers_on = ["long_rest"]
  on_depleted = [{spend = {resource = "second_wind", amount = 1}}]

  [resource_action.rage]
  name = "Rage"
  spends = {resource = "rages", amount = 1}
  restores = {resource = "hit_points", amount = 1}

  [resource_action.second_wind]\
  """

  setup_all do
    {:ok, system: resources_with("[resource_action.second_wind]", @rages)}
  end

  defp usage(used), do: %{used: used, temporary: 0}

  defp state(system, character, id) do
    {:ok, resources} = Characters.resources(system, character)
    resources[id]
  end

  defp used(system, character) do
    {:ok, {_effects, resolved}} = Characters.resolved_state(system, character)
    resolved[{"resource", "rages", "used"}]
  end

  defp spend_times(system, character, n) do
    Enum.reduce(1..n, character, fn _, character ->
      {:ok, character} = Characters.spend(system, character, "rages", 1)
      character
    end)
  end

  describe "resources/2" do
    test "reports whether the formula holds, on resources declaring one", %{system: system} do
      assert state(system, ResourcesFixture.character(level: 2), "rages") ==
               %{current: 2, max: 2, unlimited: false}

      assert state(system, ResourcesFixture.character(level: 3), "rages") ==
               %{current: 2, max: 2, unlimited: true}

      refute Map.has_key?(
               state(system, ResourcesFixture.character(level: 3), "second_wind"),
               :unlimited
             )
    end
  end

  describe "spending while unlimited" do
    test "always succeeds and counts past the max", %{system: system} do
      raged = spend_times(system, ResourcesFixture.character(level: 3), 5)

      assert raged.resource_usage["rages"] == usage(5)
      assert used(system, raged) == 5
      assert state(system, raged, "rages") == %{current: 0, max: 2, unlimited: true}
    end

    test "runs no hook on reaching 0", %{system: system} do
      raged = spend_times(system, ResourcesFixture.character(level: 3), 2)

      assert state(system, raged, "second_wind").current == 1
    end

    test "an action spending it is available, and performed, with none left",
         %{system: system} do
      raged = spend_times(system, ResourcesFixture.character(level: 3), 2)

      {:ok, actions} = Characters.resource_actions(system, raged)
      assert actions["rage"].available

      {:ok, raged, _} = Characters.perform(system, raged, "rage")
      assert used(system, raged) == 3
    end

    test "a clamped spend has no overflow", %{system: system} do
      assert {:ok, raged, %{overflow: 0}} =
               Characters.spend(system, ResourcesFixture.character(level: 3), "rages", 7,
                 overflow: :clamp
               )

      assert used(system, raged) == 7
    end
  end

  describe "restoring and recovering while unlimited" do
    test "a restore takes from the whole count", %{system: system} do
      raged = spend_times(system, ResourcesFixture.character(level: 3), 5)
      {:ok, restored} = Characters.restore(system, raged, "rages", 2)

      assert used(system, restored) == 3
    end

    test "its recovery event resets the count", %{system: system} do
      raged = spend_times(system, ResourcesFixture.character(level: 3), 5)
      {:ok, rested} = Characters.trigger_event(system, raged, "long_rest")

      assert used(system, rested) == 0
    end
  end

  describe "an event emptying it" do
    setup do
      # Rages, also emptied by a short rest.
      rages =
        String.replace(
          @rages,
          ~s|recovers_on = ["long_rest"]\n|,
          ~s|recovers_on = ["long_rest"]\ndepletes_on = ["short_rest"]\n|
        )

      system = resources_with("[resource_action.second_wind]", rages)

      {:ok, system: system}
    end

    test "leaves its count alone while unlimited", %{system: system} do
      raged = spend_times(system, ResourcesFixture.character(level: 3), 5)
      {:ok, rested} = Characters.trigger_event(system, raged, "short_rest")
      assert used(system, rested) == 5

      {:ok, fresh} =
        Characters.trigger_event(system, ResourcesFixture.character(level: 3), "short_rest")

      assert used(system, fresh) == 0
    end

    test "empties it while limited", %{system: system} do
      {:ok, rested} =
        Characters.trigger_event(system, ResourcesFixture.character(level: 2), "short_rest")

      assert used(system, rested) == 2
    end
  end

  describe "while limited" do
    test "spending stops at the max, and reaching 0 runs the hook", %{system: system} do
      character = ResourcesFixture.character(level: 2)
      raged = spend_times(system, character, 2)

      assert state(system, raged, "second_wind").current == 0

      assert Characters.spend(system, raged, "rages", 1) ==
               {:error, {:insufficient_resource, "rages", 0}}
    end

    test "usage counted past the max counts as the max once the formula stops holding",
         %{system: system} do
      # Five rages used while unlimited, on a character now 2nd level.
      character =
        ResourcesFixture.character(level: 2, resource_usage: %{"rages" => usage(5)})

      assert state(system, character, "rages") == %{current: 0, max: 2, unlimited: false}

      {:ok, restored} = Characters.restore(system, character, "rages", 1)
      assert state(system, restored, "rages").current == 1
    end
  end

  describe "the load" do
    test "fails on an unlimited_when that isn't a formula string" do
      assert {:error, {:invalid_resource, message}} =
               load_with("[resource.second_wind]\nname = \"Second Wind\"\nunlimited_when = true")

      assert message =~ "resource('second_wind').unlimited_when must be a formula string"
    end

    test "fails on unlimited_when with keeps = \"current\"" do
      assert {:error, {:invalid_resource, message}} =
               load_with(
                 ~s|[resource.second_wind]\nname = "Second Wind"\nkeeps = "current"\nunlimited_when = "true"|
               )

      assert message =~ ~s|unlimited_when can't be set with keeps = "current"|
    end

    test "fails on an unlimited_when reading a node that doesn't exist" do
      assert {:error, {:undefined_ref, _}} =
               load_with(
                 ~s|[resource.second_wind]\nname = "Second Wind"\nunlimited_when = "class('nope').level >= 1"|
               )
    end

    test "only a resource declaring it gets the node", %{system: system} do
      assert Map.has_key?(system.nodes, {"resource", "rages", "unlimited"})
      refute Map.has_key?(system.nodes, {"resource", "second_wind", "unlimited"})
    end
  end

  # Loads the fixture with Second Wind's first lines replaced, and builds
  # its graph: the first error either gives, or :ok.
  defp load_with(second_wind) do
    loaded =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(
          dir,
          "concepts/resources.toml",
          ~s|[resource.second_wind]\nname = "Second Wind"|,
          second_wind
        )
      end)

    with {:ok, data} <- loaded, {:ok, _built} <- Graph.build(data), do: :ok
  end

  defp resources_with(from, to) do
    {:ok, data} =
      ResourcesFixture.load_modified(fn dir ->
        ResourcesFixture.replace_in(dir, "concepts/resources.toml", from, to)
      end)

    ExTTRPGDevTest.ClassLevelsFixture.build_system!(data)
  end
end
