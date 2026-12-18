defmodule ExTTRPGDev.RuleSystem.ResourceHookRules do
  @moduledoc """
  Reads and validates resource hooks: a resource's `on_depleted` and
  `on_replenished` entries (see "Resource hooks" below).

  The checks run as part of `ExTTRPGDev.RuleSystem.ResourceRules.validate/3`,
  so a mistake fails the load. The readers assume validated metadata.

  ## Resource hooks

  A resource's `on_depleted` entries run when a change takes its current
  value from above 0 to 0; its `on_replenished` entries when a change
  takes it from 0 to above 0. A change that doesn't cross 0 (a spend the
  temporary pool absorbs, a spend at 0) runs neither. The changes that
  run hooks are `spend`, `restore`, an event's depletions and recoveries
  (`trigger_event`, for the net change across them: a resource the event
  empties and then refills runs neither), and a resource action's spend and restore
  (`perform`). A max that changes runs none, except for a resource with
  `keeps = "current"` that applying, removing or ending a concept takes
  to 0, which runs `on_depleted` (not when a hook's `apply` or `remove`
  made the change). Each entry may:

  - `"when"` *(formula string, optional)* — the entry runs only when it's
    truthy. It may read `overflow`, a bare variable holding what the spend
    that triggered the hook left over (see `ExTTRPGDev.Characters.spend/5`
    with `overflow: :clamp`; 0 for any other change). `overflow` anywhere
    else is a parse error.
  - `"apply"` *(`{type = type_id, id = concept_id}`, optional)* — a
    concept to apply, as a resource action's `applies` (levels, `ends_on`
    and `lasts` included).
  - `"remove"` *(list of `{type, id}`, optional)* — applied concepts to
    remove; one not applied is skipped.
  - `"reset"` *(list of resource IDs, optional)* — resources to recover
    fully.
  - `"spend"` *(`{resource = id, amount = n}`, optional)* — a positive
    integer to spend from a resource. It stops at 0 rather than failing.

  An entry needs at least one of `apply`, `remove`, `reset` or `spend`.
  Every entry's `when` is evaluated against the character just after the
  change, before any entry runs; then the matching entries run in order,
  each applying, removing, resetting and spending, in that order. A
  `reset` or `spend` runs the hooks it triggers in turn. Hooks that could
  trigger each other in a cycle fail the load (a `spend` can only deplete
  and a `reset` only replenish, so every cycle is known at load; `when`
  isn't taken into account). A hook that fails at the table (a `when`
  that isn't a boolean or number) returns
  `{:invalid_hook_condition, {resource_id, :depleted | :replenished, n}, reason}`
  (`n` counting entries from 1), and the change that triggered it isn't
  made.

  Dropping to 0 hit points, massive damage and death saves, wired up in
  content:

  ```toml
  [[resource.hit_points.on_depleted]]          # any drop to 0
  apply = {type = "condition", id = "unconscious"}

  [[resource.hit_points.on_depleted]]          # massive damage
  when = "overflow >= resource('hit_points').max"
  apply = {type = "condition", id = "dead"}

  [[resource.hit_points.on_replenished]]       # healed from 0
  remove = [{type = "condition", id = "unconscious"}, {type = "condition", id = "stable"}]
  reset = ["death_save_successes", "death_save_failures"]

  [resource.death_save_failures]               # counts down: 3 left until dead
  max = 3
  [[resource.death_save_failures.on_depleted]]
  apply = {type = "condition", id = "dead"}
  ```
  """

  alias ExTTRPGDev.RuleSystem.{ResourceRules, Vocabulary}

  @resource_type Vocabulary.resource_type()
  @entry_keys ~w(when apply remove reset spend)
  @action_keys ~w(apply remove reset spend)

  @typedoc "Which change runs a hook: current dropping to 0, or rising from it."
  @type kind :: :depleted | :replenished

  @typedoc "A parsed hook entry."
  @type entry :: %{
          when: String.t() | nil,
          apply: {{type_id :: String.t(), concept_id :: String.t()}, keyword()} | nil,
          remove: [{type_id :: String.t(), concept_id :: String.t()}],
          reset: [resource_id :: String.t()],
          spend: {resource_id :: String.t(), pos_integer()} | nil
        }

  @doc """
  A resource's hook entries for `kind`, parsed, in declaration order.
  """
  @spec hooks(map(), kind()) :: [entry()]
  def hooks(meta, kind) do
    meta
    |> Map.get(Vocabulary.hook_keys()[kind], [])
    |> Enum.map(fn entry ->
      %{
        when: entry["when"],
        apply: ResourceRules.parse_applies(entry["apply"]),
        remove: Enum.map(Map.get(entry, "remove", []), &{&1["type"], &1["id"]}),
        reset: Map.get(entry, "reset", []),
        spend: parse_spend(entry["spend"])
      }
    end)
  end

  defp parse_spend(nil), do: nil
  defp parse_spend(%{"resource" => resource, "amount" => amount}), do: {resource, amount}

  @doc false
  # Checks a resource's hook lists. `known` is what
  # ResourceRules.validate/3 builds. Returns nil or an error.
  def check_hooks(path, meta, known) do
    Enum.find_value(Vocabulary.hook_keys(), fn {_kind, key} ->
      check_list("#{path}.#{key}", Map.get(meta, key), known)
    end)
  end

  defp check_list(_path, nil, _known), do: nil

  defp check_list(path, entries, known) when is_list(entries) do
    entries
    |> Enum.with_index(1)
    |> Enum.find_value(fn {entry, n} -> check_entry("#{path}[#{n}]", entry, known) end)
  end

  defp check_list(path, other, _known),
    do: hook_error("#{path} must be a list of tables, got: #{inspect(other)}")

  defp check_entry(path, entry, known) when is_map(entry) do
    extra = entry |> Map.keys() |> Enum.reject(&(&1 in @entry_keys)) |> Enum.sort()

    cond do
      extra != [] ->
        hook_error("#{path} has unknown keys: #{Enum.join(extra, ", ")}")

      not Enum.any?(@action_keys, &Map.has_key?(entry, &1)) ->
        hook_error("#{path} needs at least one of #{Enum.join(@action_keys, ", ")}")

      true ->
        Enum.find_value(
          [
            {"when", &check_when/3},
            {"apply", &check_apply/3},
            {"remove", &check_remove/3},
            {"reset", &check_reset/3},
            {"spend", &check_spend/3}
          ],
          fn {key, check} -> check.("#{path}.#{key}", entry[key], known) end
        )
    end
  end

  defp check_entry(path, other, _known),
    do: hook_error("#{path} must be a table, got: #{inspect(other)}")

  defp check_when(_path, nil, _known), do: nil

  defp check_when(path, formula, known) when is_binary(formula) do
    known = Map.put(known, :variables, [Vocabulary.overflow_variable()])
    ResourceRules.check_formula(path, formula, known, :invalid_resource)
  end

  defp check_when(path, other, _known),
    do: hook_error("#{path} must be a formula string, got: #{inspect(other)}")

  defp check_apply(path, apply, known) do
    case ResourceRules.check_applies(path, apply, known) do
      {:error, {:invalid_resource_action, message}} -> hook_error(message)
      other -> other
    end
  end

  defp check_remove(_path, nil, _known), do: nil

  defp check_remove(path, entries, known) when is_list(entries),
    do: Enum.find_value(entries, &check_removed(path, &1, known))

  defp check_remove(path, other, _known),
    do: hook_error("#{path} must be a list of {type, id} tables, got: #{inspect(other)}")

  defp check_removed(path, entry, known) do
    case entry do
      %{"type" => type, "id" => id} when map_size(entry) == 2 ->
        check_removed_concept(path, {type, id}, known)

      other ->
        hook_error("#{path} entries must be {type, id} tables, got: #{inspect(other)}")
    end
  end

  defp check_removed_concept(path, {type, id}, known) do
    cond do
      type not in known.appliable_types ->
        hook_error(
          "#{path} names type #{inspect(type)}, which isn't one of the system's " <>
            "appliable_concept_types"
        )

      not Map.has_key?(known.concepts, {type, id}) ->
        hook_error("#{path} names #{type}('#{id}'), which isn't a declared concept")

      true ->
        nil
    end
  end

  defp check_reset(_path, nil, _known), do: nil

  defp check_reset(path, ids, known) when is_list(ids),
    do: Enum.find_value(ids, &check_resource_ref(path, &1, known))

  defp check_reset(path, other, _known),
    do: hook_error("#{path} must be a list of resource IDs, got: #{inspect(other)}")

  defp check_spend(_path, nil, _known), do: nil

  defp check_spend(path, %{"resource" => resource, "amount" => amount} = spend, known)
       when map_size(spend) == 2 do
    if is_integer(amount) and amount >= 1,
      do: check_resource_ref(path <> ".resource", resource, known),
      else: hook_error("#{path}.amount must be a positive integer, got: #{inspect(amount)}")
  end

  defp check_spend(path, other, _known),
    do: hook_error("#{path} must be a table of resource and amount, got: #{inspect(other)}")

  defp check_resource_ref(path, id, known) do
    unless is_binary(id) and MapSet.member?(known.resources, id) do
      hook_error("#{path} names #{inspect(id)}, which isn't a declared #{@resource_type}")
    end
  end

  @doc false
  # Hooks run the hooks their own changes trigger, so a chain that comes
  # back to a hook it has run would never end. Every change a hook makes
  # is known statically (a `spend` can only deplete, a `reset` only
  # replenish), so any such chain is caught here, at load. Each hook list
  # is a vertex; an entry's `spend` and `reset` are edges to the lists
  # they can run. `when` isn't considered, so a cycle its conditions would
  # break still fails. Returns nil or an error naming the cycle.
  def check_cycles(concept_metadata) do
    graph =
      for {{@resource_type, id}, meta} <- concept_metadata,
          {kind, _key} <- Vocabulary.hook_keys(),
          entry <- hooks(meta, kind),
          target <- triggered(entry),
          reduce: Graph.new(type: :directed) do
        graph -> Graph.add_edge(graph, {id, kind}, target)
      end

    case Enum.find(Graph.strong_components(graph), &cycle?(graph, &1)) do
      nil -> nil
      cycle -> hook_error("resource hooks trigger each other in a cycle: #{describe(cycle)}")
    end
  end

  defp triggered(%{spend: spend, reset: reset}) do
    spent = if spend, do: [{elem(spend, 0), :depleted}], else: []
    spent ++ Enum.map(reset, &{&1, :replenished})
  end

  defp cycle?(graph, [vertex]), do: vertex in Graph.out_neighbors(graph, vertex)
  defp cycle?(_graph, _component), do: true

  defp describe(vertices) do
    vertices
    |> Enum.sort()
    |> Enum.map_join(", ", fn {id, kind} ->
      "#{@resource_type}('#{id}').#{Vocabulary.hook_keys()[kind]}"
    end)
  end

  defp hook_error(message), do: {:error, {:invalid_resource, message}}
end
