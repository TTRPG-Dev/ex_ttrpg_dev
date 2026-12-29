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
  - `:apply` — `false` when the selected concept is attributed to the
    character but not applied: the character *is* that concept (an elf),
    but its mechanics don't apply, because they're already in the
    character's values (a creature's stat block). Only meaningful on a root
    decision. See `ExTTRPGDev.Characters.attributed_concepts/2`. Defaults
    to `true`.
  - `:unknown_fields` — the saved decision's JSON keys this version of the
    library doesn't know, kept so they're written back on save (see
    `ExTTRPGDev.Characters.UnknownFields`). Defaults to `%{}`.
  """

  alias ExTTRPGDev.Characters.UnknownFields

  @type scope :: nil | {String.t(), String.t()}

  @type t :: %__MODULE__{
          scope: scope(),
          choice: String.t(),
          selection: String.t() | nil,
          text: String.t() | nil,
          apply: boolean(),
          unknown_fields: UnknownFields.t()
        }

  defstruct [:scope, :choice, :selection, text: nil, apply: true, unknown_fields: %{}]

  @json_keys ~w(scope choice selection text apply)

  @doc "Builds a decision."
  def new(scope, choice, selection),
    do: %__MODULE__{scope: scope, choice: choice, selection: selection}

  @doc """
  Encodes a decision for character JSON. A `nil` scope stays `null`; a
  `{type, id}` scope is encoded as `"type:id"`. `"text"` is written only
  when the decision has text, and `"apply"` only when it's `false`, so
  other decisions keep their shape. Unknown fields are written back.
  """
  def to_json_map(%__MODULE__{} = decision) do
    %{
      "scope" => encode_scope(decision.scope),
      "choice" => decision.choice,
      "selection" => decision.selection
    }
    |> put_text(decision.text)
    |> put_apply(decision.apply)
    |> UnknownFields.put(decision.unknown_fields, @json_keys)
  end

  @doc """
  Decodes a decision from its character-JSON map form. A decision without
  `"apply"` is applied, as `"apply"` is only written when `false`. Keys it
  doesn't know are kept in `:unknown_fields`.

  Raises `ArgumentError` when `"apply"` isn't a boolean (a hand-edited
  file): reading it as either value would silently change what the
  character's concepts contribute.
  """
  def from_json_map(%{"scope" => scope, "choice" => choice} = map) do
    %__MODULE__{
      scope: decode_scope(scope),
      choice: choice,
      selection: Map.get(map, "selection"),
      text: Map.get(map, "text"),
      apply: decode_apply(map, choice),
      unknown_fields: UnknownFields.take(map, @json_keys)
    }
  end

  defp decode_apply(map, choice) do
    case Map.get(map, "apply", true) do
      apply when is_boolean(apply) ->
        apply

      other ->
        raise ArgumentError,
              "decision #{inspect(choice)} apply must be a boolean, got: #{inspect(other)}"
    end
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

  defp put_apply(map, true), do: map
  defp put_apply(map, false), do: Map.put(map, "apply", false)
end
