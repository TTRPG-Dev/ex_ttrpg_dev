defmodule ExTTRPGDev.Characters.SubChoices do
  @moduledoc """
  The options of a concept's sub-choices: the raw list a choice declares,
  and the ones still valid for a character.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.valid_sub_choices/4`); this module hosts the
  implementation, shared by the pending-choice listing and resolution.
  """

  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.RuleSystem.Expression
  alias ExTTRPGDev.RuleSystem.OptionFilter
  alias ExTTRPGDev.RuleSystem.PcAvailability
  alias ExTTRPGDev.RuleSystem.TableRules
  alias ExTTRPGDev.RuleSystem.Vocabulary

  @gate_key Vocabulary.option_available_when_key()

  @typedoc """
  An option left out because its `option_available_when` formula couldn't be
  evaluated (e.g. it compared a dice value): the option, the formula with the
  option bound, and the evaluation error.
  """
  @type gate_error :: %{option: String.t(), expr: String.t(), reason: term()}

  @doc """
  The raw option list for a sub-choice definition.

  Reads the system's concept metadata and its types' level fields
  (`RuleModule.level_fields/1`), as in `t:context/0`. See
  `ExTTRPGDev.Characters.sub_choice_options/2` for documentation.
  """
  @spec options(
          %{
            required(:concept_metadata) => map(),
            required(:level_fields) => %{String.t() => String.t()},
            optional(atom()) => term()
          },
          map()
        ) :: [term()]
  def options(%{concept_metadata: concept_metadata, level_fields: level_fields}, choice_def) do
    type = choice_def["type"]

    if TableRules.table_choice?(choice_def),
      do: [],
      else:
        concept_metadata
        |> declared_or_all_options(choice_def)
        |> OptionFilter.filter_ids(
          {type, level_fields[type]},
          concept_metadata,
          choice_def["filter"]
        )
  end

  @doc """
  Whether `choice_def` gates its options with `option_available_when`, so
  finding its valid options needs the character's resolved nodes.
  """
  def gated?(choice_def), do: is_binary(Map.get(choice_def, @gate_key))

  @typedoc """
  What finding a character's valid options reads: the system's concept
  metadata and its types' level fields (`RuleModule.level_fields/1`), the
  character's decisions, and its resolved nodes. `resolved` is
  only read for a gated choice (see `gated?/1`), and may be `nil` otherwise.
  """
  @type context :: %{
          concept_metadata: map(),
          level_fields: %{String.t() => String.t()},
          decisions: [Decision.t()],
          resolved: map() | nil
        }

  @doc """
  The valid options of a sub-choice and the gate errors met finding them.

  An option is valid when player-character building offers it (it doesn't
  set `pc_available = false`), no same-type choice under the same scope
  already selected it and, if the choice has `option_available_when`, that
  formula is true for it against the context's `resolved`.

  See `ExTTRPGDev.Characters.valid_sub_choices/4` for documentation.
  """
  @spec valid(context(), {String.t(), String.t()}, map()) :: {[String.t()], [gate_error()]}
  def valid(%{concept_metadata: concept_metadata} = context, scope, choice_def) do
    context
    |> options(choice_def)
    |> Enum.filter(&PcAvailability.available?(concept_metadata, choice_def["type"], &1))
    |> reject_sibling_selections(concept_metadata, scope, choice_def, context.decisions)
    |> apply_gate(choice_def, context.resolved)
  end

  defp reject_sibling_selections(
         options,
         concept_metadata,
         {scope_type, scope_id} = scope,
         choice_def,
         decisions
       ) do
    choice_type = choice_def["type"]

    already_chosen =
      decisions
      |> Enum.filter(fn
        %Decision{scope: ^scope, choice: choice} ->
          cd = get_in(concept_metadata, [{scope_type, scope_id}, "choices", choice]) || %{}
          cd["type"] == choice_type

        _ ->
          false
      end)
      |> MapSet.new(& &1.selection)

    Enum.reject(options, &MapSet.member?(already_chosen, &1))
  end

  defp apply_gate(options, %{@gate_key => formula}, resolved) when is_binary(formula) do
    {kept, errors} =
      Enum.reduce(options, {[], []}, fn option, {kept, errors} ->
        bound = Expression.bind_concept(formula, Vocabulary.option_variable(), option)

        case evaluate_gate(bound, resolved) do
          {:ok, true} -> {[option | kept], errors}
          {:ok, false} -> {kept, errors}
          {:error, reason} -> {kept, [gate_error(option, bound, reason) | errors]}
        end
      end)

    {Enum.reverse(kept), Enum.reverse(errors)}
  end

  defp apply_gate(options, _choice_def, _resolved), do: {options, []}

  # Truthiness as an effect's `when` has it: a boolean, or a number (true
  # unless 0). Anything else, such as dice, has no truth value.
  defp evaluate_gate(formula, resolved) do
    case Expression.evaluate(formula, resolved) do
      {:ok, b} when is_boolean(b) -> {:ok, b}
      {:ok, n} when is_number(n) -> {:ok, n != 0}
      {:ok, other} -> {:error, {:not_a_condition, other}}
      {:error, _reason} = error -> error
    end
  end

  defp gate_error(option, expr, reason), do: %{option: option, expr: expr, reason: reason}

  # A choice's explicit `options` list wins; without one, every concept of
  # the choice's type is eligible.
  defp declared_or_all_options(concept_metadata, choice_def) do
    case choice_def["options"] do
      options when is_list(options) ->
        options

      _ ->
        choice_type = choice_def["type"]

        concept_metadata
        |> Enum.filter(fn {{t, _}, _} -> t == choice_type end)
        |> Enum.map(fn {{_, id}, _} -> id end)
        |> Enum.sort()
    end
  end
end
