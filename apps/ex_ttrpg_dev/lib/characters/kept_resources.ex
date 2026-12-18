defmodule ExTTRPGDev.Characters.KeptResources do
  @moduledoc false
  # Writes down what a change to a character did to its kept resources
  # (`keeps = "current"`; see "Resources, events and resource actions" in
  # ExTTRPGDev.RuleSystem.ResourceRules).
  #
  # A kept resource's usage records the max it was counted against, and
  # evaluation counts it again against a moved max (Characters.Resources
  # .usage_effects/3). That reads a max that drops and comes back as never
  # having dropped: 10 of 13, max to 6, back to 13 reads 10 of 13. So every
  # change to a character (Characters.Change.finish/3) records the clamp
  # here: applying or removing a concept (exhaustion, then greater
  # restoration), but also an item, a level or an answered choice. A kept
  # resource a change takes to 0 runs its on_depleted hooks.

  alias ExTTRPGDev.Characters.{Change, Effects, ResourceHooks, ResourceUsage}
  alias ExTTRPGDev.RuleSystem.{ResourceRules, Vocabulary}

  @resource_type Vocabulary.resource_type()

  @doc false
  # Every kept resource whose max `change` moved is counted against the new
  # max and records it, except those in `change.full`, which are refilled
  # against it (see Characters.Change). Returns `{:ok, character}`, a
  # hook's `{:error, reason}`, or `{:error, {:evaluation_failed, reason}}`
  # when the character after the change can't be evaluated. A character
  # that couldn't be evaluated before it has no old max to clamp against,
  # so the change goes through unclamped: it may be what repairs the
  # character (unequipping the item that broke it).
  def after_change(system, %Change{} = change) do
    case kept(system) do
      [] ->
        {:ok, change.after}

      kept ->
        with {:ok, resolved_after} <- Effects.resolved_nodes(system, change.after),
             do: record_against_before(system, change, kept, resolved_after)
    end
  end

  defp record_against_before(system, change, kept, resolved_after) do
    case Effects.resolved_nodes(system, change.before) do
      {:ok, resolved_before} ->
        moves =
          for {id, meta} <- kept,
              do: {id, meta, old_max(change, resolved_before, id), max_of(resolved_after, id)}

        record_all(system, change, moves)

      {:error, {:evaluation_failed, _}} ->
        {:ok, change.after}
    end
  end

  # `moves` holds each kept resource's `{id, meta, old_max, new_max}`.
  defp record_all(system, change, moves) do
    {character, crossings} =
      Enum.reduce(moves, {change.after, []}, fn {id, meta, old, new}, acc ->
        record(acc, {id, meta}, old, new)
      end)

    if change.run_hooks,
      do: ResourceHooks.run_all(system, character, Enum.reverse(crossings)),
      else: {:ok, character}
  end

  defp old_max(change, resolved_before, id),
    do: if(id in change.full, do: :full, else: max_of(resolved_before, id))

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
