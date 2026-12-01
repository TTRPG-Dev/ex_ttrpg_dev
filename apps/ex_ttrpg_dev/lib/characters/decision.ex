defmodule ExTTRPGDev.Characters.Decision do
  @moduledoc """
  A single choice recorded on a character.

  - `:scope` — `nil` for root character-building choices (race, class, ...);
    `{type_id, concept_id}` for a choice declared by that concept, including
    progression scopes (`{"character_progression", progression_id}`).
  - `:choice` — the choice identifier within the scope: a concept type ID at
    root scope, a declared choice key or canonical progression choice ID
    (`"choice_N"`) otherwise.
  - `:selection` — the selected concept ID, or a value-method label for value
    progressions (e.g. `"rolled"`). `nil` when the choice was answered with
    text instead.
  - `:text` — the words a choice was answered with: a text entry rolled or
    picked from a table, or text the player wrote themselves (a bond, a
    personality trait). `nil` for a concept selection. Stored verbatim, so
    the character keeps it even if the table later changes.
  """

  @type scope :: nil | {String.t(), String.t()}

  @type t :: %__MODULE__{
          scope: scope(),
          choice: String.t(),
          selection: String.t() | nil,
          text: String.t() | nil
        }

  defstruct [:scope, :choice, :selection, text: nil]

  @doc "Builds a decision."
  def new(scope, choice, selection),
    do: %__MODULE__{scope: scope, choice: choice, selection: selection}

  @doc """
  Encodes a decision for character JSON. A `nil` scope stays `null`; a
  `{type, id}` scope is encoded as `"type:id"`. `"text"` is written only
  when the decision has text, so concept selections keep their shape.
  """
  def to_json_map(%__MODULE__{} = decision) do
    %{
      "scope" => encode_scope(decision.scope),
      "choice" => decision.choice,
      "selection" => decision.selection
    }
    |> put_text(decision.text)
  end

  @doc "Decodes a decision from its character-JSON map form."
  def from_json_map(%{"scope" => scope, "choice" => choice} = map) do
    %__MODULE__{
      scope: decode_scope(scope),
      choice: choice,
      selection: Map.get(map, "selection"),
      text: Map.get(map, "text")
    }
  end

  defp encode_scope(nil), do: nil
  defp encode_scope({type, id}), do: "#{type}:#{id}"

  defp decode_scope(nil), do: nil

  defp decode_scope(scope_str) do
    [type, id] = String.split(scope_str, ":", parts: 2)
    {type, id}
  end

  defp put_text(map, nil), do: map
  defp put_text(map, text), do: Map.put(map, "text", text)
end
