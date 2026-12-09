defmodule ExTTRPGDev.RuleSystem.PcAvailability do
  @moduledoc """
  Reads and validates `pc_available` (see "Keys on selectable concepts" in
  `ExTTRPGDev.RuleSystem.Loader`): whether player-character building offers
  a concept, as a root option or as an option of a concept's choice.

  The key only narrows what is offered. It never makes a decision invalid,
  so a saved character or a creature that selects such a concept still
  loads and evaluates.
  """

  alias ExTTRPGDev.RuleSystem.Vocabulary

  @key Vocabulary.pc_available_key()

  @doc """
  Checks that every concept's `pc_available`, where set, is a boolean.

  Returns `:ok`, or `{:error, {:invalid_pc_available, message}}` for the
  first concept found with another value.
  """
  @spec validate(map()) :: :ok | {:error, {:invalid_pc_available, String.t()}}
  def validate(concept_metadata) do
    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, fn
      {{type_id, id}, %{@key => value}} when not is_boolean(value) ->
        {:error,
         {:invalid_pc_available,
          "#{type_id}('#{id}').#{@key} must be true or false, got: #{inspect(value)}"}}

      _ ->
        nil
    end)
  end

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
