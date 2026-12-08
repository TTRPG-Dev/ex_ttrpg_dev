defmodule ExTTRPGDev.CLI.Server.Handlers.Links do
  @moduledoc """
  Handles `characters.link` and `characters.unlink`: embedding a character
  instantiated from a concept (a Wild Shape form, a familiar) in a saved
  character under a label, and removing it.

  Showing a linked character is `characters.show` with `linked`, in
  `Handlers.Characters`.
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.Server.{Common, Errors}
  alias ExTTRPGDev.RuleSystems

  def handle(
        %{
          "command" => "characters.link",
          "character" => slug,
          "label" => label,
          "concept_type" => type_id,
          "concept_id" => concept_id
        } = msg,
        state
      )
      when is_binary(type_id) and is_binary(concept_id) do
    owner = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(owner)

    with :ok <- check_label(label),
         :ok <- check_free(owner, label),
         {:ok, linked} <- Characters.instantiate(system, type_id, concept_id),
         {:ok, linked} <- Common.rename_instance(linked, msg["name"]),
         updated = %{owner | linked_characters: Map.put(owner.linked_characters, label, linked)},
         :ok <- Characters.save_character(updated, true) do
      {:ok, %{character: slug, label: label, name: linked.name}, state}
    else
      {:error, reason} -> {:error, Errors.message(reason)}
    end
  end

  def handle(%{"command" => "characters.unlink", "character" => slug, "label" => label}, state) do
    owner = Characters.load_character!(slug)

    with {:ok, linked, links} <- pop_link(owner, label),
         :ok <- Characters.save_character(%{owner | linked_characters: links}, true) do
      {:ok, %{character: slug, label: label, name: linked.name}, state}
    else
      {:error, reason} -> {:error, Errors.message(reason)}
    end
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}

  defp pop_link(owner, label) do
    case Map.pop(owner.linked_characters, label) do
      {nil, _links} -> {:error, {:unknown_link, label}}
      {linked, links} -> {:ok, linked, links}
    end
  end

  # Labels are chosen by the caller; a blank one couldn't be named back.
  defp check_label(label) when is_binary(label) do
    if String.trim(label) == "", do: {:error, :blank_link_label}, else: :ok
  end

  defp check_label(label), do: {:error, {:invalid_linked_character_label, [label]}}

  # Linking over an existing label would silently drop that character
  # (and its table-time state); unlink it first.
  defp check_free(owner, label) do
    if Map.has_key?(owner.linked_characters, label),
      do: {:error, {:link_exists, label}},
      else: :ok
  end
end
