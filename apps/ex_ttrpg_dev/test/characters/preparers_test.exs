defmodule ExTTRPGDevTest.Characters.Preparers do
  # Which preparing concept owns a concept, for its always-prepared items.
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{Character, Decision, Preparers}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @cleric {"class", "cleric"}
  @wizard {"class", "wizard"}
  @preparers [@cleric, @wizard]

  defp system(concept_metadata), do: %LoadedSystem{concept_metadata: concept_metadata}
  defp character(decisions), do: %Character{decisions: decisions}

  defp owned_by(system, character, active) do
    parents = Preparers.parents(system, character, active)
    Map.new(@preparers, &{&1, Preparers.owned_concepts(parents, &1, @preparers, active)})
  end

  test "a concept a class grants is that class's alone" do
    system =
      system(%{
        @cleric => %{"grants" => [%{"type" => "feature", "id" => "channel_divinity"}]},
        @wizard => %{}
      })

    active = [@cleric, @wizard, {"feature", "channel_divinity"}]
    owned = owned_by(system, character([]), active)

    assert {"feature", "channel_divinity"} in owned[@cleric]
    refute {"feature", "channel_divinity"} in owned[@wizard]
  end

  test "a concept chosen under the subclass is the class's" do
    system =
      system(%{
        @cleric => %{"choices" => %{"subclass" => %{"type" => "class"}}},
        {"class", "life_domain"} => %{"choices" => %{"blessing" => %{"type" => "feature"}}},
        @wizard => %{}
      })

    decisions = [
      %Decision{scope: @cleric, choice: "subclass", selection: "life_domain"},
      %Decision{scope: {"class", "life_domain"}, choice: "blessing", selection: "disciple"}
    ]

    active = [@cleric, @wizard, {"class", "life_domain"}, {"feature", "disciple"}]
    owned = owned_by(system, character(decisions), active)

    for concept <- [{"class", "life_domain"}, {"feature", "disciple"}] do
      assert concept in owned[@cleric]
      refute concept in owned[@wizard]
    end
  end

  test "a concept that leads back to no class is every class's" do
    owned = owned_by(system(%{}), character([]), [@cleric, @wizard, {"race", "aasimar"}])

    assert {"race", "aasimar"} in owned[@cleric]
    assert {"race", "aasimar"} in owned[@wizard]
  end

  test "parents that form a cycle lead to no class" do
    a = {"feature", "a"}
    b = {"feature", "b"}

    system =
      system(%{
        a => %{"grants" => [%{"type" => "feature", "id" => "b"}]},
        b => %{"grants" => [%{"type" => "feature", "id" => "a"}]}
      })

    owned = owned_by(system, character([]), [@cleric, @wizard, a, b])

    assert a in owned[@wizard] and b in owned[@cleric]
  end
end
