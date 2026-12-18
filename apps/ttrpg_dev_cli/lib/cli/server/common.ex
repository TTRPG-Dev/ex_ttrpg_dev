defmodule ExTTRPGDev.CLI.Server.Common do
  @moduledoc """
  Request and response helpers shared by the server's handler modules.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.CLI.{RequiredChoices, Serializer}
  alias ExTTRPGDev.CLI.Server.Errors

  @doc """
  Parses the optional `display_mode` field of a request into the atom the
  serializer's display templates understand. Unknown values fall back to
  `:default`.
  """
  def parse_display_mode(msg) do
    case Map.get(msg, "display_mode", "default") do
      "verbose" -> :verbose
      "succinct" -> :succinct
      _ -> :default
    end
  end

  @doc """
  The standard response body for mutate-then-report handlers: the character
  serialized against a single DAG evaluation, plus its recomputed pending
  choices rendered in the request's display mode (see
  `serialize_pending/4`).

  Includes `:pending_choice_errors` — a (usually empty) list of progressions
  whose `required_count`/`available_when` expression failed to evaluate, so
  a malformed rule-system config surfaces to the caller instead of just
  vanishing from `:pending_choices`.
  """
  def character_with_choices_response(system, character, slug, msg) do
    {_effects, resolved} = Errors.unwrap!(Characters.resolved_state(system, character))

    {:ok, %{choices: choices, errors: errors}} =
      Characters.pending_choices(system, character, resolved)

    mode = parse_display_mode(msg)

    system
    |> Serializer.serialize_character(character, slug, mode, resolved)
    |> Map.put(:pending_choices, serialize_pending(choices, system, character, mode))
    |> Map.put(:pending_choice_errors, errors)
  end

  @doc """
  Serializes the library's pending choices, plus the character's
  unanswered required choices (see `ExTTRPGDev.CLI.RequiredChoices`).
  """
  def serialize_pending(choices, system, character, mode) do
    choices
    |> Serializer.serialize_choices_list(system, mode)
    |> RequiredChoices.merge_into(system, character)
  end

  @doc """
  Fetches a generated-but-unsaved character held under `temp_id`, raising
  (toward the dispatch rescue boundary) when none exists.
  """
  def fetch_pending!(state, temp_id) do
    Map.get(state.pending, temp_id) || raise("no pending character: #{inspect(temp_id)}")
  end

  @doc """
  Raises (toward the dispatch rescue boundary) unless `character` has the
  concept at `scope` (see `ExTTRPGDev.Characters.has_concept?/3`), so a
  sub-choice selection is never saved for a concept the character lacks.
  A table answer is refused the same way by the library.
  """
  def check_has_concept!(system, character, scope) do
    unless Characters.has_concept?(system, character, scope) do
      raise(Errors.message({:concept_not_held, scope}))
    end
  end

  @doc """
  Raises (toward the dispatch rescue boundary) unless `selection` is one of
  `valid_options`.
  """
  def validate_concept_selection!(selection, valid_options) do
    unless selection in valid_options do
      raise("#{inspect(selection)} is not available for this character and progression")
    end
  end

  @doc """
  Parses the `answer` to a table choice: `"roll"`, `{"pick": roll}` with
  a whole number, or `{"text": text}` with a string. Anything else is
  passed on as the JSON value it arrived as, which
  `ExTTRPGDev.Characters.resolve_table_choice/5` refuses as
  `{:invalid_answer, answer}`, so the error quotes what the client sent.
  """
  def parse_table_answer("roll"), do: :roll
  def parse_table_answer(%{"pick" => roll}) when is_integer(roll), do: {:pick, roll}
  def parse_table_answer(%{"text" => text}) when is_binary(text), do: {:text, text}
  def parse_table_answer(other), do: other

  @doc """
  What answering a table choice gave: the roll (`nil` for the player's own
  text) and how the entry reads.
  """
  def table_result(system, %{roll: roll, entry: entry}),
    do: %{roll: roll, label: Serializer.table_entry_label(system, entry)}

  @doc """
  Adds a decision to a saved character. If its choice grants an item
  (`grants_to = "inventory"`, e.g. starting armor), the item is added too:
  a saved character's inventory was built at `build_finish`, so a choice
  answered after it would otherwise grant nothing.

  Returns `{character, inventory_errors}`. Don't use this while building:
  `build_finish` derives inventory from every decision, so the item would
  be added twice.
  """
  def record_decision(system, character, decision) do
    {:ok, %{items: items, errors: errors}} =
      Character.inventory_from_decisions([decision], system)

    {%{
       character
       | decisions: character.decisions ++ [decision],
         inventory: character.inventory ++ items
     }, errors}
  end

  @doc """
  Names an instantiated character `name`, with the slug that follows from
  it, or leaves it named after its concept when `name` is `nil`.

  Returns `{:ok, character}`, or `{:error, :invalid_name}` when `name`
  isn't text or has no letter or digit. Checking the slug alone isn't
  enough: slugify turns whitespace into underscores, so `"   "` would
  become the valid slug `"___"`.
  """
  def rename_instance(character, nil), do: {:ok, character}

  def rename_instance(character, name) when is_binary(name) do
    if String.match?(name, ~r/[\p{L}\p{N}]/u) do
      slug = Character.slugify(name)
      {:ok, %{character | name: name, metadata: %{character.metadata | slug: slug}}}
    else
      {:error, :invalid_name}
    end
  end

  def rename_instance(_character, _name), do: {:error, :invalid_name}
end
