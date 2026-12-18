defmodule ExTTRPGDev.CLI.RequiredChoices do
  @moduledoc """
  Unanswered `required = true` choices: the system's character building
  choices the character has no root decision for (an alignment), and the
  choices of its root concepts (its race, class, background, and the
  concepts chosen through their choices).

  The builder asks these as it goes, but a saved character can still lack
  one: it was built before its system added the choice (the Acolyte's
  characteristics, in dnd_5e_srd 2.2.0), or by a client that skipped it.
  `ExTTRPGDev.Characters.pending_choices/3` doesn't list them, because the
  library doesn't read `required`; this module adds them to the CLI's
  pending choices and to its random resolution.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.{Character, Decision}
  alias ExTTRPGDev.CLI.Serializer
  alias ExTTRPGDev.CLI.Server.Common
  alias ExTTRPGDev.RuleSystem.InstanceRules
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  The unanswered required choices, serialized like the builder's pending
  sub-choices: missing building choices first, in the system's order
  (`ExTTRPGDev.CLI.Serializer.pending_building_choice/2`), then the
  sub-choices. A concept choice with no options left is dropped, as the
  builder skips it: nothing could answer it.
  """
  def pending(%LoadedSystem{} = system, %Character{} = character) do
    building =
      for %{concept_type: type, required: true} <- missing_building_choices(system, character),
          do: Serializer.pending_building_choice(system, type)

    Enum.filter(building ++ pending_sub_choices(system, character), &answerable?/1)
  end

  defp pending_sub_choices(system, character) do
    # Only root decisions and what their choices reach, on purpose (this
    # is active_concepts/2, not the sheet's active_concepts(system,
    # character)). The library already lists the choices of everything
    # else: a class taken by multiclassing makes only its `multiclass`
    # table's `choices`, and a concept picked through a progression makes
    # its choices once per pick. Listing their required choices here would
    # ask for choices those rules leave out.
    character.decisions
    |> Characters.active_concepts(system.concept_metadata)
    |> Enum.sort()
    |> Enum.flat_map(fn {type, id} ->
      Serializer.serialize_concept_sub_choices(type, id, character, system)
    end)
  end

  @doc """
  The system's character building choices (`[[character_choice]]`) the
  character has no root decision for, required or not, in the system's
  order. A character built before its system added a building choice
  lacks it. An instantiated character has none: its root decisions are
  its concept's, not a builder's.
  """
  def missing_building_choices(%LoadedSystem{} = system, %Character{} = character) do
    if instantiated?(system, character) do
      []
    else
      made = MapSet.new(for %Decision{scope: nil, choice: type} <- character.decisions, do: type)

      Enum.reject(
        system.module.character_building_choices,
        &MapSet.member?(made, &1.concept_type)
      )
    end
  end

  @doc """
  Answers a building choice the character is missing with `selection`,
  one of the options the builder offers for it
  (`ExTTRPGDev.CLI.Serializer.building_choice_options/2`), as a root
  decision (`scope: nil`, like the builder's).

  The character's `pending_choice_slots` are recomputed, as build_finish
  and leveling do: the new concept can bring selection progressions (a
  class's spells known), whose options are capped by the level each slot
  was earned at.

  Returns `{:ok, character, inventory_errors}` (see
  `ExTTRPGDev.CLI.Server.Common.record_decision/3`), or `{:error, reason}`
  when `type` isn't a building choice of the system, the character already
  made it, the character was instantiated, `selection` isn't offered, or the
  character can't be evaluated (`{:evaluation_failed, reason}`).
  """
  def answer_building_choice(%LoadedSystem{} = system, %Character{} = character, type, selection) do
    decision = %Decision{scope: nil, choice: type, selection: selection}

    # A slot whose expression fails is left out; the same expression
    # failing is reported in the response's pending_choice_errors.
    with :ok <- check_missing(system, character, type),
         :ok <- check_offered(system, type, selection),
         {updated, inventory_errors} = Common.record_decision(system, character, decision),
         {:ok, %{slots: slots}} <- Characters.compute_pending_choice_slots(system, updated) do
      {:ok, %{updated | pending_choice_slots: slots}, inventory_errors}
    end
  end

  defp check_missing(system, character, type) do
    cond do
      not Enum.any?(system.module.character_building_choices, &(&1.concept_type == type)) ->
        {:error, {:not_a_building_choice, type}}

      instantiated?(system, character) ->
        {:error, {:instantiated, type}}

      Enum.any?(missing_building_choices(system, character), &(&1.concept_type == type)) ->
        :ok

      true ->
        {:error, {:building_choice_made, type}}
    end
  end

  # Instantiation makes the concept itself the first root decision (see
  # ExTTRPGDev.Characters.instantiate/3); building makes only building
  # choices' root decisions. So the first root decision tells them apart.
  # InstanceSheet.source/2 looks for any root decision selecting an
  # instantiable concept, which would also catch a built character whose
  # race has fixed_values (nothing keeps those out of the builder's
  # options) and hide all its missing building choices.
  defp instantiated?(system, character) do
    case Enum.find(character.decisions, &(&1.scope == nil)) do
      %Decision{choice: type, selection: id} when is_binary(id) ->
        not building_choice?(system, type) and instantiable?(system, {type, id})

      _ ->
        false
    end
  end

  defp building_choice?(system, type),
    do: Enum.any?(system.module.character_building_choices, &(&1.concept_type == type))

  defp instantiable?(system, key) do
    case system.concept_metadata[key] do
      nil -> false
      meta -> InstanceRules.instantiable?(meta)
    end
  end

  defp check_offered(system, type, selection) do
    if Enum.any?(Serializer.building_choice_options(system, type), &(&1.id == selection)),
      do: :ok,
      else: {:error, {:not_a_building_option, type, selection}}
  end

  @doc """
  `serialized` pending choices plus the required ones not among them.
  """
  def merge_into(serialized, %LoadedSystem{} = system, %Character{} = character) do
    listed = MapSet.new(serialized, &key/1)
    serialized ++ Enum.reject(pending(system, character), &MapSet.member?(listed, key(&1)))
  end

  @doc """
  Randomly answers everything pending: the library's choices
  (`ExTTRPGDev.Characters.random_resolve_all/2`) and the required ones
  (`random_resolve/2`), in turn, until neither answers anything. Either
  can make the other's choices pending: a required table can roll a
  concept that raises what a progression requires, and a progression can
  pick a concept with required choices of its own.

  Returns `{:ok, character, resolutions}`, with resolutions in the order
  they were made, or the library's `{:error, {:evaluation_failed, reason}}`.
  """
  def random_resolve_all(%LoadedSystem{} = system, %Character{} = character),
    do: random_resolve_all(system, character, [])

  defp random_resolve_all(system, character, acc) do
    with {:ok, character, library} <- Characters.random_resolve_all(system, character),
         {:ok, character, required} <- random_resolve(system, character) do
      case library ++ required do
        [] -> {:ok, character, acc}
        resolutions -> random_resolve_all(system, character, acc ++ resolutions)
      end
    end
  end

  @doc """
  Answers each unanswered required choice at random: a table choice is
  rolled, a concept choice picks one of its options (adding the item, for
  a choice that grants one). Repeats until none is left, since an answer
  can make a concept with its own required choices active.

  Returns `{:ok, character, resolutions}`, with resolutions shaped like
  `ExTTRPGDev.Characters.random_resolve_all/2`'s, or
  `{:error, {:evaluation_failed, reason}}` when answering a missing
  building choice leaves a character that can't be evaluated. Listing what's
  pending also evaluates the character, for gated sub-choice options. That
  raises with the protocol message (`Errors.unwrap!/1`), like rendering
  the character does.
  """
  def random_resolve(%LoadedSystem{} = system, %Character{} = character),
    do: random_resolve(system, character, [], %{})

  # `skipped` holds the keys of choices that couldn't be answered, as map
  # keys. They
  # stay pending, so without it the loop would pick them again forever.
  defp random_resolve(system, character, acc, skipped) do
    pending = Enum.reject(pending(system, character), &Map.has_key?(skipped, key(&1)))

    case pending do
      [] ->
        {:ok, character, Enum.reverse(acc)}

      [choice | _] ->
        # Before {updated, resolution}, which an error tuple also matches.
        case answer(system, character, choice) do
          {:error, reason} ->
            {:error, reason}

          {updated, resolution} ->
            random_resolve(system, updated, [resolution | acc], skipped)

          :skip ->
            random_resolve(system, character, acc, Map.put(skipped, key(choice), true))
        end
    end
  end

  # A roll the library refuses is left pending for the player, as the
  # library's own random resolution does: the player sees why when they
  # answer it.
  defp answer(system, character, %{table: _} = choice) do
    case Characters.resolve_table_choice(
           system,
           character,
           {choice.scope_type, choice.scope_id},
           choice.id,
           :roll
         ) do
      {:ok, updated, %{entry: entry}} -> {updated, table_resolution(choice, entry)}
      {:error, _reason} -> :skip
    end
  end

  defp answer(system, character, %{building_choice: true} = choice) do
    %{id: selection} = Enum.random(choice.options)

    # The selection is one of the options, so only the inventory errors
    # answer_building_choice passes on, which don't stop the resolution (see
    # the sub-choice clause below), and a character the answer leaves
    # unevaluable, which does, are left.
    case answer_building_choice(system, character, choice.id, selection) do
      {:ok, updated, _inventory_errors} ->
        {updated, resolution(choice, choice.id, selection, nil)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp answer(system, character, choice) do
    scope = {choice.scope_type, choice.scope_id}
    %{id: selection} = Enum.random(choice.options)
    decision = %Decision{scope: scope, choice: choice.id, selection: selection}
    concept_type = Characters.fetch_choice_def!(system, scope, choice.id)["type"]

    # An item it grants is added now, as resolve_choice does. Inventory
    # errors (a malformed item spec) are the system's, and build_finish
    # would have hit them too, so they don't stop the resolution.
    {updated, _inventory_errors} = Common.record_decision(system, character, decision)
    {updated, resolution(choice, concept_type, selection, nil)}
  end

  defp table_resolution(choice, {:text, text}), do: resolution(choice, nil, nil, text)

  defp table_resolution(choice, {:concept, type, id}),
    do: resolution(choice, type, id, nil)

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

  defp answerable?(%{table: _}), do: true
  defp answerable?(%{options: [_ | _]}), do: true
  defp answerable?(_choice), do: false

  # A building choice has no scope, like a progression, and its id is a
  # concept type, which a progression's id could equal: the flag tells
  # them apart.
  defp key(choice) do
    {Map.get(choice, :building_choice, false), Map.get(choice, :scope_type),
     Map.get(choice, :scope_id), choice.id}
  end
end
