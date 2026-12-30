defmodule ExTTRPGDev.RuleSystem.PcAvailability do
  @moduledoc """
  Reads and validates `pc_available` (see below): whether player-character
  building offers a concept, as a root option or as an option of a
  concept's choice.

  The key only narrows what is offered. It never makes a decision invalid,
  so a saved character or a creature that selects such a concept still
  loads and evaluates.

  ## pc_available

  `"pc_available"` *(boolean, optional)* — `false` keeps the concept out of
  what player-character building offers. Defaults to `true`. A concept
  with `pc_available = false` isn't:

  - a root option of a character-building choice
    (`ExTTRPGDev.Characters.root_concept_ids/2`, random generation);
  - an option of a concept's choice: it's left out of pending sub-choices
    and random resolution, and refused when the choice is answered
    (`ExTTRPGDev.Characters.valid_sub_choices/4`). A subrace or subclass
    only creatures have can still be listed in its parent's `options`;
  - an option of a selection progression
    (`ExTTRPGDev.Characters.concept_options/4`).

  A table entry naming such a concept is still rolled or picked: the
  author put that concept on that table, so the key doesn't filter
  entries.

  It never invalidates a decision: a saved character that selects such a
  concept still loads and evaluates, and an instantiable concept's
  `"decisions"` may select it (a creature-only race).

  The load fails with `{:invalid_pc_available, message}` when the value
  isn't a boolean, when every root concept of a character-building
  choice's type is hidden, or when every option of a choice on an offered
  concept is hidden (a choice that could never be answered). Choices on
  a hidden or instantiable concept aren't checked, since only creatures
  reach them; a concept reached only through hidden concepts should be
  marked hidden too.
  """

  alias ExTTRPGDev.RuleSystem.{InstanceRules, Selections, Vocabulary}
  alias ExTTRPGDev.RuleSystem.Selections.Selection

  @key Vocabulary.pc_available_key()

  @doc """
  Checks every concept's `pc_available`, and that it leaves player-character
  building something to offer wherever it hides options.

  `building_types` are the concept types of the system's character-building
  choices. The load fails when:

  - a concept's `pc_available` isn't a boolean;
  - a building choice's type has root concepts but every one sets
    `pc_available = false`, so building (and random generation) would have
    nothing to pick;
  - a choice on an offered concept has options but every one sets
    `pc_available = false`, so the choice could never be answered. Choices
    on a concept that isn't offered (it sets `pc_available = false`) or that
    is instantiable (a creature) aren't checked: only creatures reach them.

  Returns `:ok`, or `{:error, {:invalid_pc_available, message}}` for the
  first problem found.
  """
  @spec validate(map(), [String.t()], %{String.t() => String.t()}) ::
          :ok | {:error, {:invalid_pc_available, String.t()}}
  def validate(concept_metadata, building_types, level_fields) do
    choices =
      concept_metadata
      |> Selections.all([])
      |> Enum.filter(&(&1.route in [:choice, :inventory_choice]))

    with :ok <- check_values(concept_metadata),
         :ok <- check_roots(concept_metadata, building_types) do
      check_choices(concept_metadata, choices, level_fields)
    end
  end

  defp check_values(concept_metadata) do
    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, fn
      {{type_id, id}, %{@key => value}} when not is_boolean(value) ->
        error("#{type_id}('#{id}').#{@key} must be true or false, got: #{inspect(value)}")

      _ ->
        nil
    end)
  end

  defp check_roots(concept_metadata, building_types) do
    Enum.find_value(building_types, :ok, fn type_id ->
      roots = Selections.root_ids(concept_metadata, type_id)

      if roots != [] and not Enum.any?(roots, &available?(concept_metadata, type_id, &1)) do
        error(
          "every #{type_id} a character can start with sets #{@key} = false " <>
            "(#{roots |> Enum.sort() |> Enum.join(", ")}), so building has none to offer"
        )
      end
    end)
  end

  # Choices on a concept that isn't offered, or that is instantiable (a
  # creature), aren't checked: only creatures reach them.
  defp check_choices(concept_metadata, choices, level_fields) do
    Enum.find_value(choices, :ok, fn %Selection{from: from} = choice ->
      meta = concept_metadata[from]

      if available?(meta) and not InstanceRules.instantiable?(meta),
        do: check_choice(concept_metadata, choice, level_fields)
    end)
  end

  defp check_choice(concept_metadata, %Selection{path: path, type: type} = choice, level_fields) do
    options =
      for {_type, id} <- Selections.concepts(choice, concept_metadata, level_fields), do: id

    if options != [] and not Enum.any?(options, &available?(concept_metadata, type, &1)) do
      error(
        "#{path}: every option sets #{@key} = false " <>
          "(#{options |> Enum.sort() |> Enum.join(", ")}), so the choice can't be answered"
      )
    end
  end

  defp error(message), do: {:error, {:invalid_pc_available, message}}

  @doc """
  Whether player-character building offers the concept with this metadata.
  True unless the concept sets `pc_available = false`.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.PcAvailability.available?(%{"name" => "Elf"})
      true

      iex> ExTTRPGDev.RuleSystem.PcAvailability.available?(%{"pc_available" => false})
      false

  """
  @spec available?(map()) :: boolean()
  def available?(meta), do: Map.get(meta, @key, true) != false

  @doc """
  Whether player-character building offers concept `id` of `type_id`. A
  concept missing from `concept_metadata` counts as offered, so an option
  list naming one behaves as it does without the key.
  """
  @spec available?(map(), String.t(), String.t()) :: boolean()
  def available?(concept_metadata, type_id, id),
    do: available?(Map.get(concept_metadata, {type_id, id}, %{}))
end
