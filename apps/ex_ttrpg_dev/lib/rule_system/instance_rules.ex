defmodule ExTTRPGDev.RuleSystem.InstanceRules do
  @moduledoc """
  Reads and validates the concepts a character can be instantiated from:
  those with `fixed_values` (see "Instantiable concepts" below).
  Instantiating one is `ExTTRPGDev.Characters.instantiate/3`.

  `validate/2` runs when the graph is built, so a creature that leaves a
  generated node out, or names one that doesn't exist, fails the load
  instead of an instantiation at the table. The readers assume validated
  metadata.

  ## Instantiable concepts

  A concept with `fixed_values` is one a character can be instantiated
  from, with `ExTTRPGDev.Characters.instantiate/3`: a creature, an NPC, a
  pregenerated character. The character is built from the concept's
  values instead of rolled. The library owns no type for these; any
  concept type can have them. Keys:

  - `"fixed_values"` *(table, required)* — the value of every `generated`
    node in the system, keyed by node reference (e.g.
    `"ability('strength').base_score" = 12`). Values are integers, as a
    rolled value is. A key that isn't a generated node, or a generated
    node left out, fails the load.
  - `"decisions"` *(list of `{choice = type_id, selection = concept_id}`,
    optional)* — root decisions the instantiated character starts with,
    which make those concepts active (e.g. a size or a challenge rating).
    Each must select a defined concept. On a concept without
    `fixed_values` it's ignored, with a warning unless the system lists
    `"decisions"` in `custom_metadata_keys`.
    - `apply` *(boolean, optional, default `true`)* — `false` attributes
      the concept to the character without applying it, for a concept
      whose mechanics the stat block already includes (a drow is an elf).
      The concept, and every concept its choices reach, contributes
      nothing, adds nothing to the character's lists, grants no starting
      equipment and has no required choices; see
      `ExTTRPGDev.Characters.attributed_concepts/2`. Not allowed on the
      `class_concept_type`, whose levels always apply. Content using it
      should set a `library_requirement`, since an older library would
      apply the concept.

  The instantiated character also has a root decision selecting the
  concept itself, so the concept's own `contributes` (hit points, armor
  class, speed) apply, and its `starting_equipment` is granted.

  ```toml
  [creature.wolf]
  name = "Wolf"
  fixed_values = {"ability('strength').base_score" = 12, "ability('dexterity').base_score" = 15}
  decisions = [{choice = "challenge_rating", selection = "cr_1_4"}]
  contributes = [{target = "character_trait('max_hit_points').points", value = 11}]

  [creature.drow]
  decisions = [{choice = "race", selection = "elf", apply = false}]
  ```

  Mistakes in either key on an instantiable concept fail the load with
  `{:invalid_instantiable_concept, message}`. Listing `"decisions"` in
  `custom_metadata_keys` doesn't change that: on a concept with
  `fixed_values` it is always read as the instance's decisions.
  """

  alias ExTTRPGDev.RuleSystem.{Expression, Node}

  @doc """
  Checks every concept's `fixed_values` and `decisions` against the
  system's nodes and concepts. `class_type` is the module's
  `class_concept_type` (`nil` without class levels): a decision of that
  type must apply.

  Returns `:ok`, or `{:error, {:invalid_instantiable_concept, message}}`
  for the first problem found.
  """
  @spec validate(map(), map(), String.t() | nil) ::
          :ok | {:error, {:invalid_instantiable_concept, String.t()}}
  def validate(nodes, concept_metadata, class_type \\ nil) do
    generated =
      for {key, %Node{type: :generated}} <- nodes, into: MapSet.new(), do: key

    concept_metadata
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {key, meta} ->
      case check_concept(key, meta, generated, {concept_metadata, class_type}) do
        :ok -> nil
        {:error, message} -> {:error, {:invalid_instantiable_concept, message}}
      end
    end)
  end

  @doc "Whether a character can be instantiated from a concept's metadata."
  @spec instantiable?(map()) :: boolean()
  def instantiable?(meta), do: Map.has_key?(meta, "fixed_values")

  @doc """
  An instantiable concept's fixed values, as generated values:
  `%{{type_id, concept_id, field} => integer}`.
  """
  @spec fixed_values(map()) :: %{optional({String.t(), String.t(), String.t()}) => integer()}
  def fixed_values(meta) do
    Map.new(meta["fixed_values"], fn {ref, value} ->
      {:ok, key} = Expression.parse_ref(ref)
      {key, value}
    end)
  end

  @doc """
  An instantiable concept's decisions, as `{choice, selection, apply}`, in
  the order the concept lists them. `apply` is the decision's `apply`,
  `true` when it has none.
  """
  @spec decisions(map()) :: [{String.t(), String.t(), boolean()}]
  def decisions(meta) do
    meta
    |> Map.get("decisions", [])
    |> Enum.map(fn %{"choice" => choice, "selection" => selection} = decision ->
      {choice, selection, Map.get(decision, "apply", true)}
    end)
  end

  defp check_concept({type, id}, meta, generated, context) do
    path = "#{type}('#{id}')"

    # `decisions` without `fixed_values` is never read; the loader warns
    # about it instead of failing, as a system may use the key for itself.
    if instantiable?(meta) do
      with :ok <- check_fixed_values(path, meta["fixed_values"], generated) do
        check_decisions(path, Map.get(meta, "decisions", []), context)
      end
    else
      :ok
    end
  end

  # Every generated node must be fixed, so instantiating never rolls.
  defp check_fixed_values(path, values, generated) when is_map(values) do
    with :ok <- check_each_fixed_value(path, values, generated) do
      fixed = values |> Map.keys() |> Enum.map(&elem(Expression.parse_ref(&1), 1)) |> MapSet.new()

      case generated |> MapSet.difference(fixed) |> Enum.sort() do
        [] ->
          :ok

        missing ->
          {:error,
           "#{path}.fixed_values leaves out generated node(s) " <>
             Enum.map_join(missing, ", ", &ref/1) <>
             "; every generated node needs a value, since an instantiated character isn't rolled"}
      end
    end
  end

  defp check_fixed_values(path, values, _generated) do
    {:error, "#{path}.fixed_values must be a table of node references, got: #{inspect(values)}"}
  end

  defp check_each_fixed_value(path, values, generated) do
    values
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {ref, value} ->
      case check_fixed_value(path, ref, value, generated) do
        :ok -> nil
        error -> error
      end
    end)
  end

  defp check_fixed_value(path, ref, value, generated) do
    case Expression.parse_ref(ref) do
      :error ->
        {:error,
         "#{path}.fixed_values key #{inspect(ref)} isn't a node reference; " <>
           "expected \"type('id').field\""}

      {:ok, key} ->
        cond do
          not MapSet.member?(generated, key) ->
            {:error,
             "#{path}.fixed_values names #{ref}, which isn't a generated node; " <>
               "only generated nodes take fixed values"}

          not is_integer(value) ->
            {:error,
             "#{path}.fixed_values #{ref} must be an integer, as a rolled value is, " <>
               "got: #{inspect(value)}"}

          true ->
            :ok
        end
    end
  end

  defp check_decisions(path, decisions, context) when is_list(decisions) do
    decisions
    |> Enum.with_index(1)
    |> Enum.find_value(:ok, fn {decision, n} ->
      case check_decision("#{path}.decisions[#{n}]", decision, context) do
        :ok -> nil
        error -> error
      end
    end)
  end

  defp check_decisions(path, decisions, _context) do
    {:error, "#{path}.decisions must be a list, got: #{inspect(decisions)}"}
  end

  defp check_decision(
         path,
         %{"choice" => choice, "selection" => selection} = decision,
         {concept_metadata, class_type}
       )
       when is_binary(choice) and is_binary(selection) do
    apply = Map.get(decision, "apply", true)

    cond do
      not Map.has_key?(concept_metadata, {choice, selection}) ->
        {:error, "#{path} selects #{choice}('#{selection}'), which isn't defined"}

      not is_boolean(apply) ->
        {:error, "#{path} apply must be true or false, got: #{inspect(apply)}"}

      # Class levels read the first class decision whether it applies or
      # not, so an unapplied class would still hold every level.
      apply == false and choice == class_type ->
        {:error,
         "#{path} can't set apply = false on #{choice}('#{selection}'): " <>
           "#{choice} is the class concept type, and class levels always apply"}

      true ->
        :ok
    end
  end

  defp check_decision(path, decision, _context) do
    {:error,
     "#{path} must be {choice = type_id, selection = concept_id}, got: #{inspect(decision)}"}
  end

  defp ref({type, id, field}), do: "#{type}('#{id}').#{field}"
end
