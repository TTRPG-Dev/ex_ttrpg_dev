defmodule ExTTRPGDev.Characters.KeptResources do
  @moduledoc false
  # Writes down what a change to a character's applied concepts did to
  # its kept resources (`keeps = "current"`; see "Resources, events and
  # resource actions" in ExTTRPGDev.RuleSystem.Loader).
  #
  # A kept resource's usage records the max it was counted against, and
  # evaluation counts it again against a moved max (Characters.Resources
  # .usage_effects/3). That reads a max that drops and comes back as never
  # having dropped: 10 of 13, max to 6, back to 13 reads 10 of 13. Applying
  # or removing a concept (exhaustion, then greater restoration) is how a
  # max mostly moves at the table, so each such change records the clamp
  # here, and a kept resource it takes to 0 runs its on_depleted hooks.

  alias ExTTRPGDev.Characters.{Effects, ResourceHooks, ResourceUsage}
  alias ExTTRPGDev.RuleSystem.{ResourceRules, Vocabulary}

  @resource_type Vocabulary.resource_type()

  @doc false
  # `before` is the character before the change and `changed` after it.
  # Every kept resource whose max the change moved is counted against the
  # new max and records it. `full` names resources the change leaves full
  # whatever their max (an event's full recoveries), which are refilled
  # against the new max instead. With `run_hooks: false` (a change a hook
  # made) the clamp is recorded but runs no hooks: the load's cycle check
  # (ResourceHookRules.check_cycles/1) only knows a hook's spend and
  # reset, so hooks reached through a hook's apply or remove could call
  # each other forever. Returns `{:ok, character}`, a hook's
  # `{:error, reason}`, or `{:error, {:evaluation_failed, reason}}` when
  # the character after the change can't be evaluated. A character that
  # couldn't be evaluated before it has no old max to clamp against, so
  # the change goes through unclamped: it may be what repairs the
  # character (unequipping the item that broke it).
  def after_change(system, before, changed, opts \\ []) do
    case kept(system) do
      [] ->
        {:ok, changed}

      kept ->
        with {:ok, resolved_after} <- Effects.resolved_nodes(system, changed),
             do: record_against_before(system, {before, changed, kept}, resolved_after, opts)
    end
  end

  defp record_against_before(system, {before, changed, kept}, resolved_after, opts) do
    case Effects.resolved_nodes(system, before) do
      {:ok, resolved_before} ->
        record_all(system, {changed, kept}, {resolved_before, resolved_after}, opts)

      {:error, {:evaluation_failed, _}} ->
        {:ok, changed}
    end
  end

  defp record_all(system, {changed, kept}, {resolved_before, resolved_after}, opts) do
    full = Keyword.get(opts, :full, [])
    run_hooks? = Keyword.get(opts, :run_hooks, true)
    old_max = &if(&1 in full, do: :full, else: max_of(resolved_before, &1))

    {character, crossings} =
      Enum.reduce(kept, {changed, []}, fn {id, meta}, acc ->
        record(acc, {id, meta}, old_max.(id), max_of(resolved_after, id))
      end)

    if run_hooks?,
      do: ResourceHooks.run_all(system, character, Enum.reverse(crossings)),
      else: {:ok, character}
  end

  defp kept(system) do
    for {{@resource_type, id}, meta} <- Enum.sort(system.concept_metadata),
        ResourceRules.keeps_current?(meta),
        do: {id, meta}
  end

  defp max_of(resolved, id), do: resolved[{@resource_type, id, Vocabulary.resource_fields().max}]

  defguardp whole(n) when is_integer(n) and n >= 0

  defp record(acc, _resource, same, same), do: acc

  # What was left against the old max, clamped to the new one. Only the
  # depleted direction can happen: clamping never raises current.
  defp record({character, crossings}, {id, meta}, old, new) when whole(old) and whole(new) do
    usage = ResourceUsage.usage_of(character, id)
    was = old - ResourceUsage.used_against(usage, old)
    now = min(was, new)
    usage = ResourceUsage.counted(%{usage | used: new - now}, meta, new)
    character = ResourceUsage.put_usage(character, id, usage)

    if was > 0 and now == 0,
      do: {character, [{id, :depleted, 0} | crossings]},
      else: {character, crossings}
  end

  defp record({character, crossings}, {id, meta}, :full, new) when whole(new) do
    usage = ResourceUsage.usage_of(character, id)
    usage = ResourceUsage.counted(%{usage | used: 0}, meta, new)
    {ResourceUsage.put_usage(character, id, usage), crossings}
  end

  defp record(acc, _resource, _old, _new), do: acc
end
