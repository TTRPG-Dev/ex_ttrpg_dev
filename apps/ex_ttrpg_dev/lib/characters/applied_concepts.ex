defmodule ExTTRPGDev.Characters.AppliedConcepts do
  @moduledoc """
  Applying concepts to a character and removing them (conditions, states
  such as raging, exhaustion), and how the applied list reaches the
  character's active concepts and the `level` nodes the loader synthesizes
  (see "Applied concepts" in `ExTTRPGDev.RuleSystem.Loader`).

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.apply_concept/5`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.Characters.{AppliedConcept, Character, Effects}
  alias ExTTRPGDev.RuleSystem.{AppliedRules, Effect, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @doc """
  Applies a concept to a character.

  See `ExTTRPGDev.Characters.apply_concept/5` for documentation.
  """
  def apply_concept(%LoadedSystem{} = system, %Character{} = character, {type_id, id}, opts) do
    with {:ok, entry} <- entry(system, type_id, id, opts[:level]) do
      {:ok, put_entry(character, entry)}
    end
  end

  @doc """
  Removes an applied concept from a character.

  See `ExTTRPGDev.Characters.remove_concept/4` for documentation.
  """
  def remove_concept(%LoadedSystem{} = system, %Character{} = character, {type_id, _id} = key) do
    applied? = Enum.any?(character.applied_concepts, &(AppliedConcept.key(&1) == key))

    # An applied entry can always be removed, even one the system no
    # longer declares or can no longer apply.
    cond do
      applied? -> {:ok, delete_entry(system, character, key)}
      not AppliedRules.appliable?(system, type_id) -> {:error, {:not_appliable, type_id}}
      Map.has_key?(system.concept_metadata, key) -> {:ok, character}
      true -> {:error, {:unknown_concept, key}}
    end
  end

  @doc false
  # Builds the entry applying `{type_id, id}` at `level` would add,
  # checking the concept can be applied at it. `level` is nil when none
  # was given. Applying an entry this returns can't fail, so a caller that
  # applies alongside other changes (a resource action) checks first and
  # changes nothing on an error.
  def entry(system, type_id, id, level) do
    key = {type_id, id}

    with :ok <- check_appliable(system, type_id),
         {:ok, meta} <- fetch_concept(system, key),
         {:ok, level} <- check_level(key, AppliedRules.levels(meta), level) do
      {:ok, %AppliedConcept{type: type_id, id: id, level: level}}
    end
  end

  @doc false
  # Adds an entry to the character's applied list. A concept without
  # levels that is already applied stays as it is; a leveled one is set
  # to the entry's level. Either way it keeps its place in the list.
  @spec put_entry(Character.t(), AppliedConcept.t()) :: Character.t()
  def put_entry(%Character{applied_concepts: applied} = character, %AppliedConcept{} = entry) do
    key = AppliedConcept.key(entry)

    case Enum.find_index(applied, &(AppliedConcept.key(&1) == key)) do
      nil ->
        %{character | applied_concepts: applied ++ [entry]}

      index ->
        %{character | applied_concepts: List.update_at(applied, index, &reapply(&1, entry))}
    end
  end

  defp reapply(existing, entry), do: %{existing | level: entry.level}

  @doc false
  # Takes a concept off the character's applied list, with the answers to
  # its choices and to the choices of every concept the character has only
  # through it. Most states with a choice make it afresh each time (hex's
  # ability, enlarge or reduce), so applying it again asks again. Answers
  # under concepts the character still has some other way are kept.
  @spec delete_entry(struct(), Character.t(), {String.t(), String.t()}) :: Character.t()
  def delete_entry(system, %Character{applied_concepts: applied} = character, key) do
    removed = %{
      character
      | applied_concepts: Enum.reject(applied, &(AppliedConcept.key(&1) == key))
    }

    lost =
      MapSet.difference(
        Effects.held_concepts(system, character),
        Effects.held_concepts(system, removed)
      )

    %{removed | decisions: Enum.reject(removed.decisions, &MapSet.member?(lost, &1.scope))}
  end

  @doc """
  The `{type_id, concept_id}` keys of the character's applied concepts
  that the system can apply. An entry for a concept the system no longer
  declares, or of a type it no longer lists as appliable, is left out.
  """
  def active_keys(%LoadedSystem{} = system, %Character{} = character) do
    for entry <- character.applied_concepts,
        key = AppliedConcept.key(entry),
        AppliedRules.appliable?(system, entry.type),
        Map.has_key?(system.concept_metadata, key),
        do: key
  end

  @doc """
  The effects through which the character's applied list reaches each
  applied concept's `level` node. They're fixed values with no source, so
  they add nothing to the DAG.
  """
  def level_effects(%LoadedSystem{} = system, %Character{} = character) do
    field = Vocabulary.applied_fields().level

    for %AppliedConcept{type: type, id: id, level: level} <- character.applied_concepts,
        AppliedRules.appliable?(system, type),
        Map.has_key?(system.nodes, {type, id, field}),
        do: %Effect{source: nil, target: {type, id, field}, value: level}
  end

  defp check_appliable(system, type_id) do
    if AppliedRules.appliable?(system, type_id),
      do: :ok,
      else: {:error, {:not_appliable, type_id}}
  end

  defp fetch_concept(system, key) do
    case Map.fetch(system.concept_metadata, key) do
      {:ok, meta} -> {:ok, meta}
      :error -> {:error, {:unknown_concept, key}}
    end
  end

  defp check_level(_key, nil, nil), do: {:ok, 1}
  defp check_level(key, nil, _level), do: {:error, {:not_leveled, key}}
  defp check_level(key, _levels, nil), do: {:error, {:level_required, key}}

  defp check_level(_key, levels, level) when is_integer(level) and level >= 1 and level <= levels,
    do: {:ok, level}

  defp check_level(key, levels, level), do: {:error, {:invalid_level, key, level, levels}}
end
