defmodule ExTTRPGDev.RuleSystem.Effect do
  @moduledoc """
  A contribution to an accumulator node.

  - `:source` — `{type_id, concept_id}` of the concept that declared the
    effect, or `nil` for effects the character carries directly (awards,
    rolled values). Only effects whose source concept is active apply.
  - `:target` — `{type_id, concept_id, field_name}` node key the value
    contributes to.
  - `:value` — a number, or a formula string evaluated against resolved
    nodes (with `item.<field>` placeholders substituted from
    `:item_fields`).
  - `:when` — optional condition formula; the effect applies only when it
    evaluates truthy.
  - `:class_role` — `nil`, or which class position the source class must
    hold for the effect to apply in a system with class levels: `:first`
    (the class chosen at creation; authored as `first_class_only = true`)
    or `:additional` (a class taken later by multiclassing).
  - `:item_fields` — field map of the inventory item that granted this
    effect (`%{}` otherwise); the substitution source for `item.<field>`
    references in `:value` and `:when`.
  - `:gate` — node keys of which at least one must resolve to 1 or more
    for the effect to apply, checked before `:when`; empty for no gate.
    Set only on the effects of a concept the character has through a
    grant, gated on its `granted` node (see
    `ExTTRPGDev.RuleSystem.GrantRules`), and never saved.
  - `:unknown_fields` — only for an effect saved on a character: the saved
    entry's JSON keys this version of the library doesn't know, kept so
    they're written back on save (see `ExTTRPGDev.Characters.UnknownFields`).
    Never read in evaluation.
  """

  @type node_key :: {String.t(), String.t(), String.t()}

  @type t :: %__MODULE__{
          source: {String.t(), String.t()} | node_key() | nil,
          target: node_key(),
          value: number() | String.t(),
          when: String.t() | nil,
          class_role: :first | :additional | nil,
          item_fields: %{optional(String.t()) => term()},
          gate: [node_key()],
          unknown_fields: %{optional(String.t()) => term()}
        }

  defstruct [
    :source,
    :target,
    :value,
    :when,
    :class_role,
    item_fields: %{},
    gate: [],
    unknown_fields: %{}
  ]
end
