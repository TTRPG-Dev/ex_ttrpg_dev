defmodule ExTTRPGDev.RuleSystem.PcAvailability do
  @moduledoc """
  Reads and validates `pc_available` (see "Keys on selectable concepts" in
  `ExTTRPGDev.RuleSystem.Loader`): whether player-character building offers
  a concept, as a root option or as an option of a concept's choice.

  The key only narrows what is offered. It never makes a decision invalid,
  so a saved character or a creature that selects such a concept still
  loads and evaluates.
  """

  alias ExTTRPGDev.RuleSystem.{InstanceRules, TableRules, Vocabulary}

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
    with :ok <- check_values(concept_metadata),
         :ok <- check_roots(concept_metadata, building_types) do
      check_choices(concept_metadata)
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
      roots = root_ids(concept_metadata, type_id)

      if roots != [] and not Enum.any?(roots, &available?(concept_metadata, type_id, &1)) do
        error(
          "every #{type_id} a character can start with sets #{@key} = false " <>
            "(#{roots |> Enum.sort() |> Enum.join(", ")}), so building has none to offer"
        )
      end
    end)
  end

  defp check_choices(concept_metadata) do
    concept_metadata
    |> Enum.sort()
    |> Enum.filter(fn {_key, meta} ->
      available?(meta) and not InstanceRules.instantiable?(meta)
    end)
    |> Enum.find_value(:ok, fn {{type_id, id}, meta} ->
      meta
      |> Map.get("choices", %{})
      |> Enum.sort()
      |> Enum.find_value(&check_choice(concept_metadata, "#{type_id}('#{id}')", &1))
    end)
  end

  defp check_choice(concept_metadata, path, {choice_id, choice_def}) when is_map(choice_def) do
    type = choice_def["type"]

    options =
      if TableRules.table_choice?(choice_def),
        do: [],
        else: option_ids(concept_metadata, choice_def)

    if options != [] and not Enum.any?(options, &available?(concept_metadata, type, &1)) do
      error(
        "#{path}.choices.#{choice_id}: every option sets #{@key} = false " <>
          "(#{options |> Enum.sort() |> Enum.join(", ")}), so the choice can't be answered"
      )
    end
  end

  defp check_choice(_concept_metadata, _path, _choice), do: nil

  # Root concepts and choice options as ExTTRPGDev.Characters lists them
  # (root_concept_ids/2, sub_choice_options/2), before this key filters
  # them. Listed here rather than called, so the rule system doesn't depend
  # on the character layer (as Graph does for option gates).
  defp root_ids(concept_metadata, type_id) do
    sub_ids =
      for {_key, meta} <- concept_metadata,
          {_id, %{"type" => ^type_id} = choice_def} <- Map.get(meta, "choices", %{}),
          id <- choice_def["options"] || [],
          into: MapSet.new(),
          do: id

    for {{^type_id, id}, _meta} <- concept_metadata, not MapSet.member?(sub_ids, id), do: id
  end

  defp option_ids(_concept_metadata, %{"options" => options}) when is_list(options), do: options

  defp option_ids(concept_metadata, %{"type" => type}) do
    for {{^type, id}, _meta} <- concept_metadata, do: id
  end

  defp option_ids(_concept_metadata, _choice_def), do: []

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
