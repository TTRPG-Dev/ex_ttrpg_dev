defmodule ExTTRPGDev.RuleSystem.Field do
  @moduledoc """
  One field a concept type's schema declares: what a concept's metadata
  key of that name holds. The format, and what each key means, is
  `ExTTRPGDev.RuleSystem.FieldRules`.

  - `type` — `:string`, `:integer`, `:number`, `:boolean`, `:dice`,
    `:enum`, `:concept`, `:list` or `:table`.
  - `required` — whether every concept of the type must set it.
  - `label` — a display name, or `nil`.
  - `min` / `max` — bounds of an `:integer` or `:number`, or `nil`.
  - `values` — an `:enum`'s allowed strings.
  - `concept_type` — the type a `:concept` field names a concept of.
  - `of` — a `:list`'s element, a `%Field{}`.
  - `fields` — a `:table`'s keys, by name.
  """

  @type type ::
          :string | :integer | :number | :boolean | :dice | :enum | :concept | :list | :table

  @type t :: %__MODULE__{
          type: type(),
          required: boolean(),
          label: String.t() | nil,
          min: number() | nil,
          max: number() | nil,
          values: [String.t()] | nil,
          concept_type: String.t() | nil,
          of: t() | nil,
          fields: %{String.t() => t()} | nil
        }

  @enforce_keys [:type]
  defstruct [
    :type,
    required: false,
    label: nil,
    min: nil,
    max: nil,
    values: nil,
    concept_type: nil,
    of: nil,
    fields: nil
  ]
end
