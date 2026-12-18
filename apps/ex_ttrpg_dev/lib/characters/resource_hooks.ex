defmodule ExTTRPGDev.Characters.ResourceHooks do
  @moduledoc false
  # Runs resource hooks (`on_depleted`, `on_replenished`; see "Resource
  # hooks" in ExTTRPGDev.RuleSystem.ResourceHookRules) after a change to a
  # resource's usage.
  #
  # A hook's own spends and resets run the hooks they trigger in turn. The
  # load refuses hooks that trigger each other in a cycle
  # (ResourceHookRules.check_cycles/1), so a chain always ends. A hook's
  # apply and remove record what they do to kept resources but run no
  # hooks for it (Change's `run_hooks`), since the check can't see that
  # route. Characters
  # are values: a hook that fails returns an error, and the caller keeps
  # the character it had before the change.

  alias ExTTRPGDev.Characters.{AppliedConcepts, Change, Effects, ResourceUsage}
  alias ExTTRPGDev.RuleSystem.{ResourceHookRules, Vocabulary}

  @resource_type Vocabulary.resource_type()

  @doc false
  # Runs the hooks a change to resource `id` triggers. `before` is the
  # character before the change and `changed` after it; `resolved` is the
  # state the change was worked out against, and `overflow` what a clamped
  # spend left over (0 for any other change). Returns `{:ok, character}`
  # or `{:error, reason}`.
  def after_change(system, before, changed, {id, resolved, overflow}) do
    case ResourceUsage.crossing(before, changed, resolved, id) do
      nil -> {:ok, changed}
      kind -> run(system, changed, {id, kind, overflow})
    end
  end

  @doc false
  # Runs the hooks for several resources changed together (an event's
  # depletions and recoveries): each resource's crossing is worked out
  # from `before` to `changed` as a whole, so a resource emptied and
  # refilled by the same change crossed neither way and runs nothing.
  # Every crossing is found before any hook runs; the hooks then run in
  # `ids` order, against the character as the earlier hooks left it.
  def after_changes(system, before, changed, {ids, resolved}) do
    ids
    |> Enum.flat_map(fn id ->
      case ResourceUsage.crossing(before, changed, resolved, id) do
        nil -> []
        kind -> [{id, kind, 0}]
      end
    end)
    |> then(&run_all(system, changed, &1))
  end

  @doc false
  # Runs the hooks for `crossings` (`{id, kind, overflow}`), in order,
  # each against the character as the earlier ones left it.
  def run_all(system, character, crossings),
    do: reduce_ok(crossings, character, &run(system, &2, &1))

  # Every entry's `when` is evaluated against the character just after the
  # change, before any entry runs, so one entry's effects can't decide
  # whether a later one applies.
  defp run(system, character, {id, kind, overflow}) do
    case ResourceHookRules.hooks(system.concept_metadata[{@resource_type, id}], kind) do
      [] ->
        {:ok, character}

      entries ->
        with {:ok, resolved} <- Effects.resolved_nodes(system, character),
             {:ok, entries} <- matching(entries, resolved, {id, kind, overflow}) do
          reduce_ok(entries, character, &run_entry(system, &2, &1))
        end
    end
  end

  defp matching(entries, resolved, {id, kind, overflow}) do
    variables = %{Vocabulary.overflow_variable() => overflow}

    entries
    |> Enum.with_index(1)
    |> reduce_ok([], fn {entry, n}, kept ->
      case met?(entry.when, resolved, variables) do
        {:ok, true} -> {:ok, [entry | kept]}
        {:ok, false} -> {:ok, kept}
        {:error, reason} -> {:error, {:invalid_hook_condition, {id, kind, n}, reason}}
      end
    end)
    |> case do
      {:ok, kept} -> {:ok, Enum.reverse(kept)}
      error -> error
    end
  end

  defp met?(nil, _resolved, _variables), do: {:ok, true}

  defp met?(formula, resolved, variables),
    do: ResourceUsage.condition(formula, resolved, variables)

  # An entry applies, then removes, then resets, then spends.
  defp run_entry(system, character, entry) do
    with {:ok, character} <- apply_concept(system, character, entry.apply),
         {:ok, character} <- reduce_ok(entry.remove, character, &remove(system, &2, &1)),
         {:ok, character} <- reduce_ok(entry.reset, character, &reset(system, &2, &1)) do
      spend(system, character, entry.spend)
    end
  end

  defp apply_concept(_system, character, nil), do: {:ok, character}

  defp apply_concept(system, character, {key, opts}) do
    system
    |> AppliedConcepts.apply_concept(character, key, opts)
    |> finish_without_hooks(system, character)
  end

  defp remove(system, character, key) do
    system
    |> AppliedConcepts.remove_concept(character, key)
    |> finish_without_hooks(system, character)
  end

  defp finish_without_hooks({:ok, %Change{} = change}, system, character),
    do: Change.finish({:ok, %{change | run_hooks: false}}, system, character)

  defp finish_without_hooks(result, system, character),
    do: Change.finish(result, system, character)

  defp reset(system, character, id) do
    with {:ok, resolved} <- Effects.resolved_nodes(system, character) do
      meta = system.concept_metadata[{@resource_type, id}]
      reset = ResourceUsage.reset(character, resolved, {id, meta})
      after_change(system, character, reset, {id, resolved, 0})
    end
  end

  defp spend(_system, character, nil), do: {:ok, character}

  # A hook's spend stops at 0: a hook reacts to what happened, and can't
  # refuse it because a tally is already nearly used up.
  defp spend(system, character, {id, amount}) do
    meta = system.concept_metadata[{@resource_type, id}]

    with {:ok, resolved} <- Effects.resolved_nodes(system, character),
         {:ok, spent, overflow} <-
           ResourceUsage.spend(character, resolved, {id, meta}, {amount, :clamp}) do
      after_change(system, character, spent, {id, resolved, overflow})
    end
  end

  defp reduce_ok(enumerable, acc, fun) do
    Enum.reduce_while(enumerable, {:ok, acc}, fn item, {:ok, acc} ->
      case fun.(item, acc) do
        {:ok, acc} -> {:cont, {:ok, acc}}
        error -> {:halt, error}
      end
    end)
  end
end
