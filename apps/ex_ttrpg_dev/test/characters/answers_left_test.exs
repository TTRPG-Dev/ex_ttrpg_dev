defmodule ExTTRPGDevTest.Characters.AnswersLeft do
  # The one count of how many answers a concept's sub-choice still takes,
  # which pending choices, table answers and resolve_choice/5 share (#345).
  use ExUnit.Case, async: true

  alias ExTTRPGDev.Characters.{Decision, Progression}
  alias ExTTRPGDevTest.TablesFixture

  setup_all do
    %{metadata: TablesFixture.system!().concept_metadata}
  end

  @storied {"feat", "storied"}

  defp pick(n),
    do: %Decision{
      scope: {"character_progression", "feat_pick"},
      choice: "choice_#{n}",
      selection: "storied"
    }

  defp bond(text), do: %Decision{scope: @storied, choice: "bond", text: text}

  test "a concept selected once takes one answer", %{metadata: metadata} do
    assert Progression.answers_left([pick(1)], metadata, @storied, "bond") == 1
    assert Progression.answers_left([pick(1), bond("a")], metadata, @storied, "bond") == 0
  end

  test "a concept picked twice takes two", %{metadata: metadata} do
    assert Progression.answers_left([pick(1), pick(2)], metadata, @storied, "bond") == 2

    assert Progression.answers_left([pick(1), pick(2), bond("a")], metadata, @storied, "bond") ==
             1
  end

  test "it never goes below 0", %{metadata: metadata} do
    assert Progression.answers_left([pick(1), bond("a"), bond("b")], metadata, @storied, "bond") ==
             0
  end

  test "a concept not picked through a progression takes one", %{metadata: metadata} do
    background = %Decision{scope: nil, choice: "background", selection: "acolyte"}

    assert Progression.answers_left([background], metadata, {"background", "acolyte"}, "bond") ==
             1
  end
end
