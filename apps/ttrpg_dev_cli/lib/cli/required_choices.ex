defmodule ExTTRPGDev.CLI.RequiredChoices do
  @moduledoc """
  Unanswered `required = true` character building choices: the system's
  building choices the character has no root decision for (an alignment).
  The builder asks these as it goes, but a saved character can still lack
  one: it was built before its system added the choice, or by a client
  that skipped it.

  `ExTTRPGDev.Characters.pending_choices/3` lists every other unanswered
  choice, its root concepts' included, but not a missing building choice,
  which has no concept yet to hang from. This module adds those to the
  CLI's pending choices and to its random resolution.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The missing required building choices, in the system's order, serialized
  like the builder's (`ExTTRPGDev.CLI.Serializer.pending_building_choice/2`).
  One with no option to offer is dropped: nothing could answer it.
  """
  def pending(%LoadedSystem{} = system, %Character{} = character) do
    for %{concept_type: type, required: true} <-
          Characters.missing_building_choices(system, character),
        choice = Serializer.pending_building_choice(system, type),
        choice.options != [],
        do: choice
  end

  @doc """
  `serialized` pending choices plus the missing required building choices.
  """
  def merge_into(serialized, %LoadedSystem{} = system, %Character{} = character),
    do: serialized ++ pending(system, character)

  @doc """
  Randomly answers everything pending: the missing required building
  choices, then the library's choices
  (`ExTTRPGDev.Characters.random_resolve_all/2`), which include those of
  the concepts the building choices select.

  Returns `{:ok, character, resolutions}`, with resolutions in the order
  they were made, or `{:error, {:evaluation_failed, reason}}`.
  """
  def random_resolve_all(%LoadedSystem{} = system, %Character{} = character) do
    with {:ok, character, building} <- random_resolve(system, character),
         {:ok, character, library} <- Characters.random_resolve_all(system, character),
         do: {:ok, character, building ++ library}
  end

  @doc """
  Answers each missing required building choice with a random option, as
  a root decision.

  Returns `{:ok, character, resolutions}`, with resolutions shaped like
  `ExTTRPGDev.Characters.random_resolve_all/2`'s, or
  `{:error, {:evaluation_failed, reason}}` when an answer leaves a
  character that can't be evaluated.
  """
  def random_resolve(%LoadedSystem{} = system, %Character{} = character) do
    system
    |> pending(character)
    |> Enum.reduce_while({:ok, character, []}, fn choice, {:ok, character, acc} ->
      case answer(system, character, choice) do
        {:ok, updated, resolution} -> {:cont, {:ok, updated, acc ++ [resolution]}}
        error -> {:halt, error}
      end
    end)
  end

  # Inventory errors (a malformed item spec) are the system's, and
  # build_finish would have hit them too, so they don't stop the
  # resolution.
  defp answer(system, character, choice) do
    %{id: selection} = Enum.random(choice.options)

    with {:ok, updated, _inventory_errors} <-
           Characters.resolve_choice(system, character, nil, choice.id, selection),
         do: {:ok, updated, resolution(choice, choice.id, selection, nil)}
  end

  defp resolution(choice, concept_type, selection, text) do
    %{
      name: choice.name,
      concept_type: concept_type,
      selection_id: selection,
      text: text,
      rolled_value: nil,
      method: nil,
      earned_at_level: nil
    }
  end
end
