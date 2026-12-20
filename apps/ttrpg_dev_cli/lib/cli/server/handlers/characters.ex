defmodule ExTTRPGDev.CLI.Server.Handlers.Characters do
  @moduledoc """
  Handles the `characters.*` lifecycle commands: generation, persistence,
  display, rolls, awards, and choice resolution.

  The character-builder flow lives in `Handlers.Build`; inventory and
  preparation commands live in `Handlers.Inventory`.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.CLI.RequiredChoices
  alias ExTTRPGDev.CLI.RollResult
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.CLI.Server.Common
  alias ExTTRPGDev.CLI.Server.Errors
  alias ExTTRPGDev.RuleSystems

  defguardp is_optional_string(value) when is_binary(value) or is_nil(value)

  def handle(%{"command" => "characters.gen", "system" => slug} = msg, state) do
    system = RuleSystems.load_system!(slug)
    character = Characters.random_character!(system)

    with {:ok, %{slots: slots, errors: slot_errors}} <-
           Characters.compute_pending_choice_slots(system, character),
         {:ok, character} <-
           Characters.auto_resolve_pending(system, %{character | pending_choice_slots: slots}) do
      temp_id = Integer.to_string(state.next_id)

      new_state = %{
        state
        | pending: Map.put(state.pending, temp_id, character),
          next_id: state.next_id + 1
      }

      data =
        Serializer.serialize_character(system, character, nil, Common.parse_display_mode(msg))
        |> Map.put(:temp_id, temp_id)
        |> Map.put(:pending_choice_slot_errors, slot_errors)

      {:ok, data, new_state}
    else
      {:error, reason} -> {:error, Errors.message(reason)}
    end
  end

  def handle(
        %{
          "command" => "characters.instantiate",
          "system" => slug,
          "concept_type" => type_id,
          "concept_id" => concept_id
        } = msg,
        state
      )
      when is_binary(type_id) and is_binary(concept_id) do
    system = RuleSystems.load_system!(slug)

    with {:ok, character} <- Characters.instantiate(system, type_id, concept_id),
         {:ok, character} <- Common.rename_instance(character, msg["name"]) do
      temp_id = Integer.to_string(state.next_id)

      new_state = %{
        state
        | pending: Map.put(state.pending, temp_id, character),
          next_id: state.next_id + 1
      }

      data =
        system
        |> Serializer.serialize_character(character, nil, Common.parse_display_mode(msg))
        |> Map.put(:temp_id, temp_id)

      {:ok, data, new_state}
    else
      {:error, reason} -> {:error, Errors.message(reason)}
    end
  end

  def handle(%{"command" => "characters.save", "temp_id" => temp_id}, state) do
    character = Common.fetch_pending!(state, temp_id)
    Characters.save_character!(character)
    new_state = %{state | pending: Map.delete(state.pending, temp_id)}
    {:ok, %{slug: character.metadata.slug}, new_state}
  end

  def handle(%{"command" => "characters.list"} = cmd, state) do
    system_filter = Map.get(cmd, "system")

    characters =
      Characters.list_characters!()
      |> Enum.flat_map(fn slug ->
        case Characters.load_character(slug) do
          {:ok, c} -> [c]
          {:error, _reason} -> []
        end
      end)
      |> Enum.filter(fn c ->
        system_filter == nil or c.metadata.rule_system == system_filter
      end)
      |> Enum.map(fn c ->
        %{
          slug: c.metadata.slug,
          name: c.name,
          rule_system: c.metadata.rule_system
        }
      end)

    {:ok, %{characters: characters}, state}
  end

  def handle(
        %{"command" => "characters.award", "character" => slug, "award" => award_id} = msg,
        state
      ) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)
    explicit_value = Map.get(msg, "value")

    case Characters.apply_award(system, character, award_id, explicit_value) do
      {:ok, updated, awarded_value} ->
        Characters.save_character!(updated, true)

        # The response reports :awarded_xp only when the award computed its
        # own amount (e.g. "level_up") rather than receiving an explicit one.
        extras = if explicit_value == nil, do: %{awarded_xp: awarded_value}, else: %{}

        data =
          system
          |> Common.character_with_choices_response(updated, slug, msg)
          |> Map.merge(extras)

        {:ok, data, state}

      {:error, reason} ->
        {:error, Errors.message(reason)}
    end
  end

  # Without a "class" (or with null), the first class gains the level. Any
  # other non-string "class" matches neither clause, so it's refused as
  # invalid arguments rather than silently levelling the first class.
  def handle(
        %{"command" => "characters.level_up", "character" => slug, "class" => class_id} = msg,
        state
      )
      when is_binary(slug) and is_optional_string(class_id),
      do: level_up(slug, class_id, msg, state)

  def handle(%{"command" => "characters.level_up", "character" => slug} = msg, state)
      when is_binary(slug) and not is_map_key(msg, "class"),
      do: level_up(slug, nil, msg, state)

  def handle(%{"command" => "characters.choices", "character" => slug} = msg, state) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    {_effects, resolved} = Errors.unwrap!(Characters.resolved_state(system, character))

    {:ok, %{choices: choices, errors: errors}} =
      Characters.pending_choices(system, character, resolved)

    {:ok,
     %{
       pending_choices:
         Common.serialize_pending(choices, system, character, Common.parse_display_mode(msg)),
       pending_choice_errors: errors
     }, state}
  end

  def handle(
        %{
          "command" => "characters.resolve_choice",
          "character" => slug,
          "progression" => progression_id,
          "selection" => selection
        } = msg,
        state
      ) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    case Characters.resolve_progression_choice(
           system,
           character,
           progression_id,
           selection,
           Map.get(msg, "value")
         ) do
      {:ok, updated} ->
        Characters.save_character!(updated, true)
        {:ok, Common.character_with_choices_response(system, updated, slug, msg), state}

      {:error, reason} ->
        {:error, Errors.message(reason)}
    end
  end

  # A table choice is answered (roll, pick or text) instead of selected.
  def handle(
        %{
          "command" => "characters.resolve_choice",
          "character" => slug,
          "scope_type" => scope_type,
          "scope_id" => scope_id,
          "choice" => choice_id,
          "answer" => answer
        } = msg,
        state
      ) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    system
    |> Characters.resolve_table_choice(
      character,
      {scope_type, scope_id},
      choice_id,
      Common.parse_table_answer(answer)
    )
    |> extra(&%{table_result: Common.table_result(system, &1)})
    |> answered(system, msg, state)
  end

  def handle(
        %{
          "command" => "characters.resolve_choice",
          "character" => _slug,
          "scope_type" => scope_type,
          "scope_id" => scope_id,
          "choice" => _choice_id,
          "selection" => _selection
        } = msg,
        state
      ),
      do: resolve_selection(msg, state, {scope_type, scope_id})

  # Without a scope, `choice` names a character building choice (a
  # concept type) the character is missing, e.g. one its system added
  # after it was built. It's answered with a root decision, as the
  # builder's build_select makes.
  def handle(
        %{
          "command" => "characters.resolve_choice",
          "character" => _slug,
          "choice" => _type,
          "selection" => _selection
        } = msg,
        state
      )
      when not is_map_key(msg, "scope_type") and not is_map_key(msg, "scope_id"),
      do: resolve_selection(msg, state, nil)

  def handle(%{"command" => "characters.random_resolve", "character" => slug} = msg, state) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    with {:ok, %{slots: slots, errors: slot_errors}} <-
           Characters.compute_pending_choice_slots(system, character),
         character = %{character | pending_choice_slots: slots},
         {:ok, updated, resolutions} <- RequiredChoices.random_resolve_all(system, character) do
      Characters.save_character!(updated, true)

      data =
        Serializer.serialize_character(system, updated, slug, Common.parse_display_mode(msg))
        |> Map.put(:resolutions, Serializer.serialize_resolutions(resolutions, system))
        |> Map.put(:pending_choice_slot_errors, slot_errors)

      {:ok, data, state}
    else
      {:error, reason} -> {:error, Errors.message(reason)}
    end
  end

  def handle(%{"command" => "characters.delete", "character" => slug}, state) do
    case Characters.delete_character(slug) do
      :ok -> {:ok, %{deleted: slug}, state}
      {:error, :not_found} -> {:error, "character not found: #{inspect(slug)}"}
    end
  end

  # Without a "slug" (or with null), the copy takes the first free
  # <source>_copy_N. Any other non-string "slug" matches neither clause, so
  # it's refused as invalid arguments rather than reaching the library.
  def handle(%{"command" => "characters.copy", "character" => source, "slug" => slug}, state)
      when is_binary(source) and is_optional_string(slug),
      do: copy(source, slug, state)

  def handle(%{"command" => "characters.copy", "character" => source} = cmd, state)
      when is_binary(source) and not is_map_key(cmd, "slug"),
      do: copy(source, nil, state)

  def handle(
        %{"command" => "characters.show", "character" => slug, "linked" => label} = msg,
        state
      )
      when is_binary(label) do
    owner = Characters.load_character!(slug)

    case Map.fetch(owner.linked_characters, label) do
      {:ok, linked} ->
        system = RuleSystems.load_system_for!(owner)

        data =
          system
          |> Serializer.serialize_character(linked, nil, Common.parse_display_mode(msg))
          |> Map.put(:linked_from, %{character: slug, name: owner.name, label: label})

        {:ok, data, state}

      :error ->
        {:error, Errors.message({:unknown_link, label})}
    end
  end

  # `"linked": null` reads as no link, so it falls through to the owner.
  def handle(%{"command" => "characters.show", "linked" => label}, _state)
      when not is_nil(label),
      do: {:error, "invalid arguments for command: \"characters.show\""}

  def handle(%{"command" => "characters.show", "character" => slug} = msg, state) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)
    data = Serializer.serialize_character(system, character, slug, Common.parse_display_mode(msg))
    {:ok, data, state}
  end

  def handle(
        %{
          "command" => "characters.roll",
          "character" => slug,
          "roll" => roll_id,
          "concept" => concept_id
        } = msg,
        state
      ) do
    case roll_options(msg) do
      {:ok, opts} ->
        character = Characters.load_character!(slug)
        system = RuleSystems.load_system_for!(character)
        result = Characters.roll!(system, character, roll_id, concept_id, opts)
        {:ok, RollResult.serialize(system, result), state}

      {:error, _message} = error ->
        error
    end
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}

  # Both optional: `"critical"`, a roll made for a critical hit (damage
  # after a critical attack), whose dice the library rolls twice over, and
  # `"source"`, the source of a held spell to read the bonus from (a spell
  # held from more than one).
  defp roll_options(msg) do
    with {:ok, critical} <- critical_option(msg["critical"]),
         {:ok, source} <- source_option(msg["source"]),
         do: {:ok, critical ++ source}
  end

  defp critical_option(nil), do: {:ok, []}
  defp critical_option(critical) when is_boolean(critical), do: {:ok, critical: critical}

  defp critical_option(other),
    do: {:error, "\"critical\" must be true or false, got: #{inspect(other)}"}

  defp source_option(nil), do: {:ok, []}
  defp source_option(source) when is_binary(source), do: {:ok, source: source}

  defp source_option(other),
    do: {:error, "\"source\" must be a concept id, got: #{inspect(other)}"}

  # The copy is the source as saved, renamed and re-keyed: everything else
  # (rolls, decisions, effects, inventory, pending slots) carries over, so
  # it's usable at once. Saving without overwrite means a slug taken
  # between choosing it and writing is refused, never clobbered.
  defp copy(source, new_slug, state) do
    with {:ok, character} <- load_copy_source(source),
         copy = rename_copy(character, source),
         {:ok, slug} <- copy_to(copy, source, new_slug) do
      {:ok, %{copied: source, created: slug, name: copy.name}, state}
    else
      {:error, reason} -> {:error, copy_error_message(source, new_slug, reason)}
    end
  end

  # A source slug that isn't valid can't name a saved character, so it's
  # reported as not found rather than as a bad slug the user didn't type
  # for the copy.
  defp load_copy_source(source) do
    case Characters.load_character(source) do
      {:error, {:invalid_slug, _}} -> {:error, :not_found}
      result -> result
    end
  end

  # A character saved without a name, or with a blank one, is named after
  # its slug, so the copy still reads as one in characters list.
  defp rename_copy(%Character{name: name} = character, source) do
    base = if is_binary(name) and String.trim(name) != "", do: name, else: source
    %{character | name: "#{base} (copy)"}
  end

  defp copy_to(copy, source, nil) do
    with {:ok, slugs} <- Characters.list_characters() do
      copy_to_next_free(copy, source, 1, MapSet.new(slugs))
    end
  end

  defp copy_to(copy, _source, slug) do
    with :ok <- save_as(copy, slug), do: {:ok, slug}
  end

  # Each refused candidate is a saved character, so this ends after at
  # most that many tries.
  defp copy_to_next_free(copy, source, n, listed) do
    slug = "#{source}_copy_#{n}"

    if MapSet.member?(listed, slug),
      do: copy_to_next_free(copy, source, n + 1, listed),
      else: try_copy_to(copy, source, n, listed)
  end

  defp try_copy_to(copy, source, n, listed) do
    slug = "#{source}_copy_#{n}"

    case save_as(copy, slug) do
      :ok -> {:ok, slug}
      {:error, :already_exists} -> copy_to_next_free(copy, source, n + 1, listed)
      {:error, {:invalid_slug, _}} -> {:error, :no_derivable_slug}
      error -> error
    end
  end

  defp save_as(copy, slug),
    do: Characters.save_character(%{copy | metadata: %{copy.metadata | slug: slug}})

  defp copy_error_message(source, _new_slug, :not_found),
    do: "character not found: #{inspect(source)}"

  defp copy_error_message(_source, slug, :already_exists),
    do: "a character with slug #{inspect(slug)} already exists"

  defp copy_error_message(_source, slug, {:invalid_slug, _}),
    do: "invalid slug #{inspect(slug)}: use letters, digits, _ and - (and keep it short)"

  # Only reachable without a given slug, when the next free <source>_copy_N
  # is too long to be a slug: from the first try if the source's own slug
  # is near the limit, or later if only the growing N pushes it over (e.g.
  # _copy_9 fits but _copy_10 doesn't).
  defp copy_error_message(source, nil, :no_derivable_slug) do
    "can't derive a slug for the copy from #{inspect(source)}; " <>
      "give one: characters copy #{source} <new_slug>"
  end

  defp copy_error_message(source, _new_slug, {:invalid_character_data, message}),
    do: "cannot copy character #{inspect(source)}: its saved data can't be read: #{message}"

  defp copy_error_message(source, _new_slug, reason),
    do: "cannot copy character #{inspect(source)}: #{inspect(reason)}"

  defp level_up(slug, class_id, msg, state) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)
    opts = if class_id, do: [class: class_id], else: []

    case Characters.level_up(system, character, opts) do
      {:ok, updated} ->
        Characters.save_character!(updated, true)
        {:ok, Common.character_with_choices_response(system, updated, slug, msg), state}

      {:error, reason} ->
        {:error, Errors.message(reason)}
    end
  end

  # Answers a choice with the message's `selection`: a sub-choice of the
  # concept at `scope`, or with `scope` nil a building choice.
  defp resolve_selection(%{"character" => slug} = msg, state, scope) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    system
    |> Characters.resolve_choice(character, scope, msg["choice"], msg["selection"])
    |> extra(&%{inventory_errors: &1})
    |> answered(system, msg, state)
  end

  # What answering a choice gave besides the character, as the response
  # fields `to_fields` makes of it.
  defp extra({:ok, character, by_product}, to_fields),
    do: {:ok, character, to_fields.(by_product)}

  defp extra(error, _to_fields), do: error

  # Saves an answered character and responds with it, its choices and
  # `fields`, or renders the refusal.
  defp answered({:ok, updated, fields}, system, msg, state) do
    Characters.save_character!(updated, true)

    data =
      system
      |> Common.character_with_choices_response(updated, msg["character"], msg)
      |> Map.merge(fields)

    {:ok, data, state}
  end

  defp answered({:error, reason}, _system, _msg, _state), do: {:error, Errors.message(reason)}
end
