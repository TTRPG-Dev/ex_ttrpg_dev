defmodule ExTTRPGDev.CLI.ConceptNotHeldTest do
  # Answering a sub-choice of a concept the character doesn't have is
  # refused, rather than saved as an orphan decision (#248). Table answers
  # are covered with the other table choice tests in server_test.exs.
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.Server

  @initial_state %{pending: %{}, next_id: 1}

  defp run(cmd, state \\ @initial_state), do: Server.handle_command(cmd, state)

  defp start_build do
    {resp, state} =
      run(%{"command" => "characters.build_start", "system" => "dnd_5e_srd", "name" => "Orla"})

    {resp.data.temp_id, state}
  end

  defp select(state, temp_id, type, id) do
    {resp, state} =
      run(
        %{
          "command" => "characters.build_select",
          "temp_id" => temp_id,
          "concept_type" => type,
          "concept_id" => id
        },
        state
      )

    assert resp.status == "ok"
    state
  end

  defp message(type, id),
    do: "the character doesn't have #{type}('#{id}'), so its choices can't be answered"

  describe "resolve_choice" do
    setup do
      {temp_id, state} = start_build()

      state =
        Enum.reduce(
          [{"class", "cleric"}, {"race", "human"}, {"background", "soldier"}],
          state,
          fn {type, id}, state -> select(state, temp_id, type, id) end
        )

      {resp, _state} = run(%{"command" => "characters.build_finish", "temp_id" => temp_id}, state)
      slug = resp.data.slug
      on_exit(fn -> Characters.delete_character(slug) end)

      %{slug: slug}
    end

    defp resolve(slug, {type, id}, choice, selection) do
      {resp, _state} =
        run(%{
          "command" => "characters.resolve_choice",
          "character" => slug,
          "scope_type" => type,
          "scope_id" => id,
          "choice" => choice,
          "selection" => selection
        })

      resp
    end

    test "refuses a sub-choice of a feat the character never picked", %{slug: slug} do
      before = Characters.load_character!(slug).decisions

      resp = resolve(slug, {"feat", "ability_score_improvement"}, "asi_point_1", "strength")

      assert resp.status == "error"
      assert resp.message == message("feat", "ability_score_improvement")
      assert Characters.load_character!(slug).decisions == before
    end

    test "refuses a sub-choice of a class the character didn't take", %{slug: slug} do
      resp = resolve(slug, {"class", "rogue"}, "skill_proficiency_1", "stealth")
      assert resp.message == message("class", "rogue")
    end

    test "still answers a sub-choice of the character's own class", %{slug: slug} do
      assert resolve(slug, {"class", "cleric"}, "skill_proficiency_1", "history").status == "ok"
    end
  end

  test "build_resolve_sub refuses a sub-choice of a concept not selected" do
    {temp_id, state} = start_build()

    {resp, ^state} =
      run(
        %{
          "command" => "characters.build_resolve_sub",
          "temp_id" => temp_id,
          "scope_type" => "class",
          "scope_id" => "cleric",
          "choice" => "skill_proficiency_1",
          "selection" => "history"
        },
        state
      )

    assert resp.message == message("class", "cleric")
  end
end
