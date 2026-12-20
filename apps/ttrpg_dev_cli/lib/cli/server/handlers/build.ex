defmodule ExTTRPGDev.CLI.Server.Handlers.Build do
  @moduledoc """
  Handles the `characters.build_*` commands: the interactive character
  builder flow. A character under construction is held in server state under
  a `temp_id` until `build_finish` (or `characters.save`) persists it.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.GrantedItems
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.CLI.Server.Common
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystems

  def handle(
        %{"command" => "characters.build_start", "system" => slug, "name" => name},
        state
      ) do
    case Character.slugify(name) do
      # Refused here, before any choices are made, rather than by the store
      # at build_finish, when the whole build would be lost.
      "" ->
        {:error,
         "can't derive a slug from name #{inspect(name)}: " <>
           "it needs at least one letter or digit"}

      character_slug ->
        start_build(slug, name, character_slug, state)
    end
  end

  def handle(
        %{
          "command" => "characters.build_select",
          "temp_id" => temp_id,
          "concept_type" => concept_type,
          "concept_id" => concept_id
        },
        state
      ) do
    character = Common.fetch_pending!(state, temp_id)
    system = RuleSystems.load_system_for!(character)
    decision = %Decision{scope: nil, choice: concept_type, selection: concept_id}
    updated = %{character | decisions: character.decisions ++ [decision]}

    sub_choices =
      Serializer.serialize_concept_sub_choices(
        concept_type,
        concept_id,
        updated,
        system
      )

    new_state = %{state | pending: Map.put(state.pending, temp_id, updated)}
    {:ok, %{sub_choices: sub_choices}, new_state}
  end

  # A table choice is answered (roll, pick or text) instead of selected.
  def handle(
        %{
          "command" => "characters.build_resolve_sub",
          "temp_id" => temp_id,
          "scope_type" => scope_type,
          "scope_id" => scope_id,
          "choice" => choice_id,
          "answer" => answer
        },
        state
      ) do
    character = Common.fetch_pending!(state, temp_id)
    system = RuleSystems.load_system_for!(character)
    scope = {scope_type, scope_id}

    case Characters.resolve_table_choice(
           system,
           character,
           scope,
           choice_id,
           Common.parse_table_answer(answer)
         ) do
      {:ok, updated, result} ->
        sub_choices =
          Serializer.serialize_concept_sub_choices(
            scope_type,
            scope_id,
            updated,
            system
          )

        new_state = %{state | pending: Map.put(state.pending, temp_id, updated)}

        {:ok, %{sub_choices: sub_choices, table_result: Common.table_result(system, result)},
         new_state}

      {:error, reason} ->
        {:error, Errors.message(reason)}
    end
  end

  def handle(
        %{
          "command" => "characters.build_resolve_sub",
          "temp_id" => temp_id,
          "scope_type" => scope_type,
          "scope_id" => scope_id,
          "choice" => choice_id,
          "selection" => selection
        },
        state
      ) do
    character = Common.fetch_pending!(state, temp_id)
    system = RuleSystems.load_system_for!(character)
    scope = {scope_type, scope_id}
    choice_def = Characters.fetch_choice_def!(system, scope, choice_id)
    Common.check_has_concept!(system, character, scope)
    valid = Errors.unwrap!(Characters.valid_sub_choices(system, scope, choice_def, character))
    Common.validate_concept_selection!(selection, valid)
    decision = %Decision{scope: scope, choice: choice_id, selection: selection}
    updated = %{character | decisions: character.decisions ++ [decision]}

    sub_choices =
      Serializer.serialize_concept_sub_choices(scope_type, scope_id, updated, system)

    new_state = %{state | pending: Map.put(state.pending, temp_id, updated)}
    {:ok, %{sub_choices: sub_choices}, new_state}
  end

  def handle(%{"command" => "characters.build_finish", "temp_id" => temp_id} = msg, state) do
    char = Common.fetch_pending!(state, temp_id)
    sys = RuleSystems.load_system_for!(char)

    {:ok, %{items: inv, errors: inventory_errors}} =
      Character.inventory_from_decisions(char.decisions, sys)

    # The inventory is rebuilt from the final decisions, so a grant that
    # already holds gives its item here.
    char = GrantedItems.sync(sys, %{char | inventory: inv})

    case Characters.compute_pending_choice_slots(sys, char) do
      {:ok, %{slots: slots, errors: slot_errors}} ->
        updated = %{char | pending_choice_slots: slots}
        Characters.save_character!(updated)
        new_state = %{state | pending: Map.delete(state.pending, temp_id)}

        data =
          Common.character_with_choices_response(sys, updated, updated.metadata.slug, msg)
          |> Map.put(:inventory_errors, inventory_errors)
          |> Map.put(:pending_choice_slot_errors, slot_errors)

        {:ok, data, new_state}

      {:error, reason} ->
        {:error, Errors.message(reason)}
    end
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}

  defp start_build(system_slug, name, character_slug, state) do
    system = RuleSystems.load_system!(system_slug)
    character = Character.gen_character!(system, [])
    character = %{character | name: name, metadata: %{character.metadata | slug: character_slug}}
    temp_id = Integer.to_string(state.next_id)
    pending = Map.put(state.pending, temp_id, character)
    new_state = %{state | pending: pending, next_id: state.next_id + 1}

    building_choices = Serializer.serialize_building_choices(system)
    {:ok, %{temp_id: temp_id, building_choices: building_choices}, new_state}
  end
end
