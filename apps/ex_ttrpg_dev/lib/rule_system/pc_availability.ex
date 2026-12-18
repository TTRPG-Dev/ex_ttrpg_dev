defmodule ExTTRPGDev.RuleSystem.PcAvailability do
  @moduledoc """
  Reads and validates `pc_available` (see "Keys on selectable concepts" in
  `ExTTRPGDev.RuleSystem.Loader`): whether player-character building offers
  a concept, as a root option or as an option of a concept's choice.

  The key only narrows what is offered. It never makes a decision invalid,
  so a saved character or a creature that selects such a concept still
  loads and evaluates.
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
  @spec validate(map(), [String.t()]) :: :ok | {:error, {:invalid_pc_available, String.t()}}
  def validate(concept_metadata, building_types) do
    choices =
      concept_metadata
      |> Selections.all([])
      |> Enum.filter(&(&1.route in [:choice, :inventory_choice]))

    with :ok <- check_values(concept_metadata),
         :ok <- check_roots(concept_metadata, choices, building_types) do
      check_choices(concept_metadata, choices)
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

  defp check_roots(concept_metadata, choices, building_types) do
    Enum.find_value(building_types, :ok, fn type_id ->
      roots = root_ids(concept_metadata, choices, type_id)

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
  defp check_choices(concept_metadata, choices) do
    Enum.find_value(choices, :ok, fn %Selection{from: from} = choice ->
      meta = concept_metadata[from]

      if available?(meta) and not InstanceRules.instantiable?(meta),
        do: check_choice(concept_metadata, choice)
    end)
  end

  defp check_choice(concept_metadata, %Selection{path: path, type: type} = choice) do
    options = for {_type, id} <- Selections.concepts(choice, concept_metadata), do: id

    if options != [] and not Enum.any?(options, &available?(concept_metadata, type, &1)) do
      error(
        "#{path}: every option sets #{@key} = false " <>
          "(#{options |> Enum.sort() |> Enum.join(", ")}), so the choice can't be answered"
      )
    end
  end

  # Root concepts as ExTTRPGDev.Characters lists them (root_concept_ids/2):
  # those no choice of the type lists among its declared options, before
  # this key filters them. Listed here rather than called, so the rule
  # system doesn't depend on the character layer (as Graph does for option
  # gates).
  defp root_ids(concept_metadata, choices, type_id) do
    sub_ids =
      for %Selection{type: ^type_id, options: options} when is_list(options) <- choices,
          id <- options,
          into: MapSet.new(),
          do: id

    for {{^type_id, id}, _meta} <- concept_metadata, not MapSet.member?(sub_ids, id), do: id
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
