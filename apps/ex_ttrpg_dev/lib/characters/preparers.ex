defmodule ExTTRPGDev.Characters.Preparers do
  @moduledoc """
  The concepts a character prepares items through, and what each owns.

  A preparing concept is one the character chose (a root decision it
  applies) or a class it took after its first (see
  `ExTTRPGDev.Characters.ClassLevels`), whose metadata has the type's
  preparation `mode_field`. In the SRD these are the character's
  spellcasting classes, so a Cleric/Wizard has two: each prepares its own
  items, with its own mode, cap, pool and level.

  What a preparing concept owns:

  - an inventory item whose `source` is that concept. An item without a
    source (added directly, or saved before items recorded one) is every
    preparing concept's, as it was when only one could prepare;
  - a concept (for its always-prepared items) that is the preparing
    concept, or leads back to it: chosen under it (its subclass), chosen
    under one of those (a choice the subclass offers), or granted by one of
    those. A concept that leads back to no preparing concept, such as a
    race, is every preparing concept's.

  Used by `ExTTRPGDev.Characters.Preparation`.
  """

  alias ExTTRPGDev.Characters.Character
  alias ExTTRPGDev.Characters.ClassLevels
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.InventoryItem
  alias ExTTRPGDev.RuleSystem.GrantRules
  alias ExTTRPGDev.RuleSystem.InventoryRules.PreparationConfig
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @type key :: {String.t(), String.t()}

  @doc """
  The character's preparing concepts as `{type_id, concept_id}`: its
  chosen concepts in decision order, then the classes it took after its
  first, in the order it took them.
  """
  @spec all(LoadedSystem.t(), Character.t(), PreparationConfig.t()) :: [key()]
  def all(%LoadedSystem{} = system, %Character{} = character, prep) do
    building_types = building_types(system)

    chosen =
      for %Decision{scope: nil, choice: type_id, selection: id, apply: true} <-
            character.decisions,
          type_id in building_types,
          do: {type_id, id}

    (chosen ++ ClassLevels.additional_classes(system, character))
    |> Enum.uniq()
    |> Enum.filter(&Map.has_key?(Map.get(system.concept_metadata, &1, %{}), prep.mode_field))
  end

  defp building_types(%LoadedSystem{module: %{character_building_choices: choices}}),
    do: Enum.map(choices, & &1.concept_type)

  defp building_types(_system), do: []

  @doc """
  The preparing concept items are activated through, with its mode.

  With a `class` concept id, that preparing concept. Without, the one
  whose mode is `activation_mode`, when there's exactly one: a character
  with two preparing classes names which it prepares for.

  Returns `{:ok, key, mode}` or `{:error, reason}`:

  - `:no_preparation_class` — the character has no preparing concept
  - `{:not_a_preparation_class, id}` — `class` names none of them
  - `{:mode_not_prepared, mode}` — the named concept's mode isn't
    `activation_mode`, or, without `class`, none's is (the first's mode)
  - `{:preparation_class_required, ids}` — without `class`, more than one
    has `activation_mode`
  """
  @spec choose(LoadedSystem.t(), Character.t(), PreparationConfig.t(), String.t() | nil) ::
          {:ok, key(), term()} | {:error, term()}
  def choose(system, character, prep, class) do
    with_modes =
      for key <- all(system, character, prep),
          do: {key, get_in(system.concept_metadata, [key, prep.mode_field])}

    pick(with_modes, prep.activation_mode, class)
  end

  defp pick([], _activation_mode, _class), do: {:error, :no_preparation_class}

  defp pick(with_modes, activation_mode, nil) do
    case Enum.filter(with_modes, fn {_key, mode} -> mode == activation_mode end) do
      [{key, mode}] ->
        {:ok, key, mode}

      [] ->
        [{_key, mode} | _] = with_modes
        {:error, {:mode_not_prepared, mode}}

      several ->
        {:error, {:preparation_class_required, for({{_type, id}, _} <- several, do: id)}}
    end
  end

  defp pick(with_modes, activation_mode, class) do
    case Enum.find(with_modes, fn {{_type, id}, _mode} -> id == class end) do
      nil -> {:error, {:not_a_preparation_class, class}}
      {key, ^activation_mode} -> {:ok, key, activation_mode}
      {_key, mode} -> {:error, {:mode_not_prepared, mode}}
    end
  end

  @doc """
  Whether `item` is the preparing concept `key`'s: its source is `key`,
  or it has none.
  """
  @spec owns_item?(key(), InventoryItem.t()) :: boolean()
  def owns_item?(key, %InventoryItem{source: source}), do: source in [nil, key]

  @doc """
  Each concept's parent, for finding which preparing concept owns it: the
  concept it was chosen under (a decision scoped to that concept, such as
  a subclass under its class, or a choice under the subclass), or else an
  `active` concept that grants it. A chosen concept's type is its
  choice's.
  """
  @spec parents(LoadedSystem.t(), Character.t(), Enumerable.t()) :: %{key() => key()}
  def parents(%LoadedSystem{} = system, %Character{} = character, active) do
    chosen =
      for %Decision{scope: {_, _} = scope, choice: choice, selection: id} <- character.decisions,
          id != nil,
          type = get_in(system.concept_metadata, [scope, "choices", choice, "type"]),
          is_binary(type),
          into: %{},
          do: {{type, id}, scope}

    granted =
      for granter <- active,
          %{type: type, id: id} <-
            GrantRules.grants(Map.get(system.concept_metadata, granter, %{})),
          into: %{},
          do: {{type, id}, granter}

    Map.merge(granted, chosen)
  end

  @doc """
  Of the `active` concepts, those the preparing concept `key` owns: itself,
  and those whose parents (see `parents/3`) lead back to it. A concept
  whose parents lead to no preparing concept is every preparing concept's.
  `preparers` are all the character's preparing concepts.
  """
  @spec owned_concepts(%{key() => key()}, key(), [key()], Enumerable.t()) :: [key()]
  def owned_concepts(parents, key, preparers, active) do
    Enum.filter(active, &(owner(&1, parents, preparers, []) in [nil, key]))
  end

  # The preparing concept `concept` leads back to through its parents, or
  # `nil`. `seen`, the concepts already followed (a short chain, so a
  # list), stops a cycle of parents (a concept chosen under one it grants)
  # from looping.
  defp owner(concept, parents, preparers, seen) do
    cond do
      concept in preparers ->
        concept

      concept in seen ->
        nil

      Map.has_key?(parents, concept) ->
        owner(parents[concept], parents, preparers, [concept | seen])

      true ->
        nil
    end
  end
end
