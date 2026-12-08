defmodule ExTTRPGDev.Characters.Tables do
  @moduledoc """
  Random tables at the table: rolling on a table, listing its entries, and
  answering a character's table choices.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.roll_table/2`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.{Character, Decision, Effects, Progression}
  alias ExTTRPGDev.RuleSystem.{Dice, TableRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @table_type Vocabulary.table_type()

  @doc """
  Rolls on a table.

  See `ExTTRPGDev.Characters.roll_table/2` for documentation.
  """
  def roll_table(%LoadedSystem{} = system, table_id) do
    with {:ok, meta} <- fetch_table(system, table_id) do
      %{total: roll} = Dice.roll(TableRules.dice(meta))
      {:ok, %{roll: roll, entry: TableRules.entry_for_roll(meta, roll)}}
    end
  end

  @doc """
  Lists a table's rows.

  See `ExTTRPGDev.Characters.table_rows/2` for documentation.
  """
  def table_rows(%LoadedSystem{} = system, table_id) do
    with {:ok, meta} <- fetch_table(system, table_id) do
      {:ok, TableRules.rows(meta)}
    end
  end

  @doc """
  Answers a choice that rolls on a table.

  See `ExTTRPGDev.Characters.resolve_table_choice/5` for documentation.
  """
  def resolve_table_choice(
        %LoadedSystem{} = system,
        %Character{} = character,
        {_type, _id} = scope,
        choice_id,
        answer
      ) do
    with {:ok, choice_def} <- fetch_table_choice(system, scope, choice_id),
         :ok <- check_has_concept(system, character, scope),
         :ok <- check_answers_left(system, character, scope, choice_id),
         {:ok, result} <- answer(system, choice_def, answer) do
      decision = decision(scope, choice_id, result.entry)
      {:ok, %{character | decisions: character.decisions ++ [decision]}, result}
    end
  end

  defp fetch_table_choice(system, {type, id}, choice_id) do
    case get_in(system.concept_metadata, [{type, id}, "choices", choice_id]) do
      nil -> {:error, {:unknown_choice, {type, id}, choice_id}}
      choice_def -> table_choice(choice_def, choice_id)
    end
  end

  defp table_choice(choice_def, choice_id) do
    if TableRules.table_choice?(choice_def),
      do: {:ok, choice_def},
      else: {:error, {:not_a_table_choice, choice_id}}
  end

  # Without this, an answer for a concept the character doesn't have is
  # saved as an orphan decision, and counts as answered if the character
  # takes the concept later.
  defp check_has_concept(system, character, scope) do
    if Effects.has_concept?(system, character, scope),
      do: :ok,
      else: {:error, {:concept_not_held, scope}}
  end

  # A concept makes its choices once per time it's selected: once for a
  # root or additional-class concept, once per progression pick otherwise
  # (two picks of the same feat make its choices twice), matching how
  # pending choices are counted.
  defp check_answers_left(system, character, scope, choice_id) do
    allowed =
      character.decisions
      |> Progression.progression_selection_counts(system.concept_metadata)
      |> Map.get(scope, 1)

    made = Enum.count(character.decisions, &(&1.scope == scope and &1.choice == choice_id))

    if made < allowed,
      do: :ok,
      else: {:error, {:choice_already_made, choice_id}}
  end

  defp answer(system, choice_def, :roll), do: roll_table(system, choice_def["table"])

  defp answer(system, choice_def, {:pick, roll}) when is_integer(roll) do
    {:ok, meta} = fetch_table(system, choice_def["table"])

    case TableRules.entry_for_roll(meta, roll) do
      nil -> {:error, {:no_table_entry, choice_def["table"], roll}}
      entry -> {:ok, %{roll: roll, entry: entry}}
    end
  end

  defp answer(_system, choice_def, {:text, text}) when is_binary(text) do
    cond do
      choice_def["allow_custom_text"] != true -> {:error, :custom_text_not_allowed}
      String.trim(text) == "" -> {:error, :blank_text}
      true -> {:ok, %{roll: nil, entry: {:text, String.trim(text)}}}
    end
  end

  defp answer(_system, _choice_def, other), do: {:error, {:invalid_answer, other}}

  defp decision(scope, choice_id, {:text, text}),
    do: %Decision{scope: scope, choice: choice_id, selection: nil, text: text}

  defp decision(scope, choice_id, {:concept, _type, id}),
    do: %Decision{scope: scope, choice: choice_id, selection: id}

  defp fetch_table(system, table_id) do
    case Map.fetch(system.concept_metadata, {@table_type, table_id}) do
      {:ok, meta} -> {:ok, meta}
      :error -> {:error, {:unknown_table, table_id}}
    end
  end
end
