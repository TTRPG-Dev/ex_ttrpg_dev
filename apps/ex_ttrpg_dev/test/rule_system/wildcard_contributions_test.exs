defmodule ExTTRPGDev.RuleSystem.WildcardContributionsTest do
  use ExUnit.Case, async: true
  alias ExTTRPGDev.RuleSystem.{Effect, Loader}

  doctest ExTTRPGDev.RuleSystem.WildcardContributions

  @module """
  [module]
  name = "Wildcard Test"
  slug = "wildcard_test"
  version = "0.0.1"

  [[concept_type]]
  id = "equipment"
  name = "Equipment"

  [[concept_type]]
  id = "feat"
  name = "Feat"
  """

  @equipment_schema """
  [fields.weapon_type]
  type = "string"

  [fields.properties]
  type = "list"
  of = {type = "string"}
  """

  # Weapons with an attack_bonus node, and a shield without one.
  @equipment """
  [equipment.longbow]
  weapon_type = "ranged"
  properties = ["heavy", "two-handed"]
  attack_bonus.type = "accumulator"
  attack_bonus.base = "0"

  [equipment.dart]
  weapon_type = "ranged"
  properties = ["finesse", "thrown"]
  attack_bonus.type = "accumulator"
  attack_bonus.base = "0"

  [equipment.rapier]
  weapon_type = "melee"
  properties = ["finesse"]
  attack_bonus.type = "accumulator"
  attack_bonus.base = "0"

  [equipment.shield]
  weapon_type = "ranged"
  """

  # Loads the equipment above plus feat('archer'), whose one contribution
  # is `lines` (TOML key = value lines) with value 2 unless they give one.
  defp load(lines) do
    dir = Path.join(System.tmp_dir!(), "ex_ttrpg_wildcard_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "concepts"))
    File.write!(Path.join(dir, "module.toml"), @module)
    File.write!(Path.join([dir, "concepts", "equipment.toml"]), @equipment)
    File.mkdir_p!(Path.join(dir, "schemas"))
    File.write!(Path.join([dir, "schemas", "equipment.toml"]), @equipment_schema)

    value = if Enum.any?(lines, &String.starts_with?(&1, "value")), do: [], else: ["value = 2"]

    File.write!(
      Path.join([dir, "concepts", "feats.toml"]),
      Enum.join(["[[feat.archer.contributes]]" | lines ++ value], "\n")
    )

    try do
      Loader.load(dir)
    after
      File.rm_rf!(dir)
    end
  end

  defp archer_effects(data), do: Enum.filter(data.effects, &(&1.source == {"feat", "archer"}))

  defp targeted_ids(data), do: for(%Effect{target: {_, id, _}} <- archer_effects(data), do: id)

  test "a filtered wildcard reaches each matching concept with the field" do
    {:ok, data} =
      load([
        ~s|target = "equipment(*).attack_bonus"|,
        ~s|filter = {weapon_type = "ranged"}|,
        ~s|when = "true"|
      ])

    # The shield is ranged too, but has no attack_bonus node: skipped.
    assert [
             %Effect{target: {"equipment", "dart", "attack_bonus"}, value: 2, when: "true"},
             %Effect{target: {"equipment", "longbow", "attack_bonus"}, value: 2, when: "true"}
           ] = archer_effects(data)
  end

  test "a filter value matches one of a list's values" do
    {:ok, data} =
      load([~s|target = "equipment(*).attack_bonus"|, ~s|filter = {properties = "finesse"}|])

    assert targeted_ids(data) == ["dart", "rapier"]
  end

  test "every filter key must match" do
    {:ok, data} =
      load([
        ~s|target = "equipment(*).attack_bonus"|,
        ~s|filter = {weapon_type = "ranged", properties = "finesse"}|
      ])

    assert targeted_ids(data) == ["dart"]
  end

  test "a wildcard without a filter reaches every concept with the field" do
    {:ok, data} = load([~s|target = "equipment(*).attack_bonus"|])

    assert targeted_ids(data) == ["dart", "longbow", "rapier"]
  end

  test "first_class_only carries to every expanded effect" do
    {:ok, data} = load([~s|target = "equipment(*).attack_bonus"|, "first_class_only = true"])

    assert data |> archer_effects() |> Enum.map(& &1.class_role) == [:first, :first, :first]
  end

  test "a wildcard that matches nothing fails the load" do
    assert {:error, {:invalid_contribution, message}} =
             load([~s|target = "equipment(*).attak_bonus"|])

    assert message =~ "feat('archer')"
    assert message =~ "matches no equipment concept with a attak_bonus node"

    assert {:error, {:invalid_contribution, message}} =
             load([
               ~s|target = "equipment(*).attack_bonus"|,
               ~s|filter = {weapon_type = "siege"}|
             ])

    assert message =~ "filtered by"
  end

  test "a filter on a single target fails the load" do
    assert {:error, {:invalid_contribution, message}} =
             load([
               ~s|target = "equipment('longbow').attack_bonus"|,
               ~s|filter = {weapon_type = "ranged"}|
             ])

    assert message =~ "only narrows a wildcard target"
  end

  test "a filter that isn't a table of plain values fails the load" do
    for filter <- [~s|filter = "ranged"|, ~s|filter = {weapon_type = ["ranged"]}|] do
      assert {:error, {:invalid_contribution, message}} =
               load([~s|target = "equipment(*).attack_bonus"|, filter])

      assert message =~ "must be a table of plain values"
    end
  end
end
