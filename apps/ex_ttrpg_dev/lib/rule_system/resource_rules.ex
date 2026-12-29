defmodule ExTTRPGDev.RuleSystem.ResourceRules do
  @moduledoc """
  Reads and validates a system's resources, recovery events and resource
  actions (see "Resources, events and resource actions" below). Using them
  at the table is `ExTTRPGDev.Characters.resources/2`, `spend/5`,
  `restore/4`, `trigger_event/3` and `perform/4`.

  `validate/2` runs when the graph is built, so a mistake in these tables
  fails the load instead of surfacing at the table. The readers assume
  validated metadata.

  ## Resources, events and resource actions

  Concepts of the reserved `"resource"` type are table-time quantities a
  character spends and recovers: hit points, Hit Dice, spell slots,
  limited-use features, item charges. The library owns no resource, event
  or action names; a system declares the concept types and their concepts.
  Keys on `"resource"` concepts:

  - `"max"` *(formula string or non-negative integer, required)* — the
    resource's maximum. A formula must resolve to a whole number (see
    "Whole-number amounts" below).
  - `"temporary"` *(boolean, optional)* — the resource also tracks a
    temporary pool (temporary hit points), spent before the resource itself.
    Setting it replaces the old value rather than stacking.
  - `"keeps"` *(`"used"` or `"current"`, optional, default `"used"`)* —
    what stays put when the max changes. With `"used"` the usage does, so
    the current value moves with the max (a level's worth of Hit Dice
    gained is a Hit Die to spend). With `"current"` what's left does,
    clamped to the new max: hit points don't rise with a higher maximum,
    and a lower one only cuts what's above it. The character's usage
    records the max it was counted against (`counted_max`; see
    `ExTTRPGDev.Characters.Character`), and is counted again against the
    max whenever it differs. Usage saved without one counts as `"used"`
    until its next change. A resource with no usage at all is full, and
    stays full as its max moves until it first changes. Every change to
    a character (applying, removing or ending a concept, an item, a level,
    an award, an answered choice) records what it did, so a clamp stays
    when the max comes back up (10 of 13, max to 6, then back to 13 is 6
    of 13). A change that takes the resource to 0 runs its `on_depleted`
    hooks, unless a hook applied or removed the concept that did: the
    load's cycle check doesn't follow that route, so it records the clamp
    and runs nothing.
  - `"depletes_on"` *(list of event IDs, optional)* — events that empty
    the resource (its usage becomes its max; the temporary pool is left
    alone). Emptying runs before `recovers_on`, so a resource that does both
    on one event keeps only that event's recovery: e.g. a budget a long
    rest grants, which mustn't carry over to be spent after a later rest
    or before the next one. A new character starts with the resource full,
    as with any resource.
  - `"recovers_on"` *(list, optional)* — what the resource recovers when an
    event is triggered. Each entry is an event ID (recover fully) or
    `{event = id, amount = formula}` (recover that much, e.g.
    `"max(1, floor(resource('hit_dice').max / 2))"`; an integer or dice).
    A formula must resolve to a whole number or dice (see "Whole-number
    amounts" below).
  - `"temporary_expires_on"` *(list of event IDs, optional)* — events that
    clear the temporary pool. Only on resources with `temporary = true`.
  - `"unlimited_when"` *(formula string, optional)* — the resource has no
    limit while this holds (`true`, or a number other than 0), such as
    rages from a barbarian's 20th level:
    `"class('barbarian').level >= 20"`. Spending it then always succeeds
    and still counts in `used`, past the max, so a formula can read how
    many times it was spent since it last recovered (a DC rising with
    each use); restoring and recovering take from that count. `current`
    keeps its rule (`max - used`, never below 0), and no `on_depleted` or
    `on_replenished` hook runs while it holds. Its `depletes_on` events
    leave it alone: it can't run out, and emptying it would set the count
    to the max. When it stops holding,
    usage above the max counts as the max, as for a max that dropped.
    Not with `keeps = "current"`, whose usage is counted against a max.
  - `"on_depleted"`, `"on_replenished"` *(lists of tables, optional)* —
    hooks run when the resource's current value drops to 0 or rises from
    it; see `ExTTRPGDev.RuleSystem.ResourceHookRules`.

  The loader adds these nodes to each resource, so formulas can read them
  (e.g. `resource('hit_points').current`):

  - `max` — a formula node from the `"max"` key.
  - `used` — an accumulator, base `0`, that the character's stored usage
    contributes to.
  - `current` — `max - used`, never below `0`. A character stores only
    usage, so when the max drops (e.g. on level loss) the current value
    drops with it, unless the resource keeps its current value (`keeps`),
    whose `used` is counted against the max it has now. A max that doesn't resolve to a non-negative integer
    (dice, a fraction) gives a current value of `0`, and spending or
    restoring the resource returns `{:invalid_resource_max, id, value}`;
    it doesn't fail the rest of the character's evaluation.
  - `temporary` — an accumulator, base `0`, holding the temporary pool;
    only on resources with `temporary = true`.
  - `unlimited` — a formula node from the `"unlimited_when"` key; only on
    resources that declare it (`resource('rages').unlimited`).

  These field names are reserved on resource concepts: authoring a node
  with one of them fails the load with `{:reserved_resource_field, ref}`,
  and contributing to one (through `contributes`, `metadata_contributions`
  or a choice's `contributes_field`) fails it with
  `{:resource_field_contribution, message}`. To raise a resource's max,
  contribute to a node its `max` formula reads.
  A missing or malformed `"max"` or `"temporary"` fails it with
  `{:invalid_resource, message}`.

  Keys on `"event"` concepts (e.g. short rest, long rest, dawn), which the
  caller triggers with `ExTTRPGDev.Characters.trigger_event/3`:

  - `"requires"` *(formula string, optional)* — must evaluate truthy for the
    event to apply (e.g. `"resource('hit_points').current >= 1"`). Unlike
    `"requires"` on selectable concepts, this is a single formula.
  - `"takes"` *(`{amount = n, unit = id}`, optional)* — how much time the
    event takes (see `ExTTRPGDev.RuleSystem.TimeRules`): triggering it also passes that
    much time, so a long rest with `{amount = 8, unit = "hour"}` ends
    8-hour effects without the caller passing the hours as well. Needs a
    system with time units; a bad one fails the load with
    `{:invalid_event, message}`.

  Keys on `"resource_action"` concepts, exchanges the caller performs with
  `ExTTRPGDev.Characters.perform/4` (e.g. spending a Hit Die to regain hit
  points):

  - `"spends"` *(`{resource = id, amount = n}`, required)* — the resource
    consumed and how much, a positive integer.
  - `"restores"` *(`{resource = id, amount = formula}`, optional)* — the
    resource restored and how much: a formula (which may produce dice, which
    are rolled, e.g. `"dice(1, 10) + ability('constitution').modifier"`) or
    a non-negative integer. A formula must resolve to a whole number or dice
    (see "Whole-number amounts" below). With `temporary = true` the amount
    is added to the resource's temporary pool instead, on top of what the
    pool holds and not capped by the max: a sorcerer creating a spell slot
    beyond its usual count. The resource must declare `temporary = true`.
    `ExTTRPGDev.Characters.set_temporary/4` replaces a pool instead, for
    temporary hit points, which don't stack.
  - `"applies"` *(`{type = type_id, id = concept_id}`, optional)* — a
    concept the action applies to the character (see
    `ExTTRPGDev.RuleSystem.AppliedRules`), e.g. Rage spending a use to apply raging. `type` must be one of
    the system's `appliable_concept_types`, and the concept declared. A
    concept with `levels` needs exactly one of `add_levels = n` (a non-zero
    integer, to gain or lose levels) or `level = n` (within `1..levels`, to
    set it), as `ExTTRPGDev.Characters.apply_concept/5` takes them; one
    without levels takes neither. `ends_on` and `lasts` (as on the
    concept, see `ExTTRPGDev.RuleSystem.AppliedRules`) replace the concept's whole
    default duration for what this action applies, as
    `ExTTRPGDev.Characters.apply_concept/5`'s options do. Performing the action spends even when the concept is
    already applied (see `ExTTRPGDev.Characters.perform/4`).

  An action needs `restores`, `applies`, or both.
  - `"during"` *(list of event IDs, optional)* — the events the action may be
    performed in. Without it the action may be performed any time.
  - `"available_when"` *(formula string, optional)* — the action may be
    performed only while this is truthy (e.g.
    `"resource('hit_points').current == 0"`); otherwise `perform/4`
    returns `{:action_unavailable, id}` and changes nothing.

  ### Rolled outcome actions

  See `ExTTRPGDev.RuleSystem.RolledActionRules`.

  ### Resource hooks

  See `ExTTRPGDev.RuleSystem.ResourceHookRules`.

  ### Whole-number amounts

  Usage is counted in whole units, so a resource's `max` and every amount
  formula (`recovers_on`, `restores` and outcome `restore` amounts) must
  resolve to a whole number (or, for amounts, dice). In formulas `/` is always fractional
  division, even between whole numbers: `3 / 2` is `1.5`. Wrap any
  division in `floor(...)` or `ceil(...)`, whichever the rules call for:

  ```toml
  # Fails at odd levels: max(1, 3 / 2) is 1.5
  amount = "max(1, resource('hit_dice').max / 2)"

  # Rounds down, as the SRD's "half your total number of Hit Dice" does
  amount = "max(1, floor(resource('hit_dice').max / 2))"
  ```

  A load can't always tell a formula's result type, so a fractional
  amount surfaces when the event or action runs: `trigger_event/3`
  returns `{:invalid_recovery_amount, ...}` and recovers nothing, and
  `perform/4` returns `{:invalid_restore_amount, ...}`. A fractional max
  reads as a current value of 0 (see above).

  ### Other checks

  The resource keys (`max`, `temporary`, `keeps`, `depletes_on`, `recovers_on`,
  `temporary_expires_on`, `unlimited_when`, `on_depleted`, `on_replenished`) and resource
  action keys (`during`, `spends`, `restores`, `applies`, `outcomes`) mean
  nothing on other concept types; finding one there logs a warning, unless
  the system lists it in `custom_metadata_keys`.

  None of these concepts is ever active (they aren't chosen), so they may
  not declare `contributes`. Mistakes in these keys fail the load with
  `{:invalid_resource, message}`,
  `{:invalid_event, message}`, `{:invalid_resource_action, message}`, or
  `{:undefined_ref, message}` for a formula reading a node that doesn't
  exist.
  """

  require Logger

  alias ExTTRPGDev.RuleSystem.{
    AppliedRules,
    Effect,
    Expression,
    ResourceHookRules,
    RolledActionRules,
    TimeRules,
    Vocabulary
  }

  @resource_type Vocabulary.resource_type()
  @event_type Vocabulary.event_type()
  @action_type Vocabulary.resource_action_type()

  @typedoc "How much of a resource an event recovers: all of it, or an amount formula."
  @type recovery_amount :: :full | String.t() | non_neg_integer()

  @typedoc """
  A parsed resource action: an exchange (`spends`, with `restores` and/or
  `applies`) or a rolled outcome action (`roll` and `outcomes`).
  """
  @type action ::
          %{
            kind: :exchange,
            spends: {resource_id :: String.t(), pos_integer()},
            restores: {resource_id :: String.t(), String.t() | non_neg_integer()} | nil,
            restores_temporary: boolean(),
            applies: {{type_id :: String.t(), concept_id :: String.t()}, keyword()} | nil,
            during: [String.t()] | nil,
            available_when: String.t() | nil
          }
          | %{
              kind: :rolled,
              roll: RolledActionRules.roll(),
              outcomes: [RolledActionRules.outcome()],
              during: [String.t()] | nil,
              available_when: String.t() | nil
            }

  @doc """
  Checks every resource's `keeps`, `depletes_on`, `recovers_on` and
  `temporary_expires_on`, every
  event's `requires`, and every resource action, against the system's
  nodes and concepts. `appliable_types` are the system's
  `appliable_concept_types`, which an action's `applies` must name.

  Returns `:ok`, or the first problem found:

  - `{:invalid_resource, message}`
  - `{:invalid_event, message}`
  - `{:invalid_resource_action, message}`
  - `{:undefined_ref, message}` — a formula reads a node that doesn't exist
  """
  @spec validate(map(), map(), [String.t()]) :: :ok | {:error, term()}
  def validate(nodes, concept_metadata, appliable_types \\ []) do
    known = known(nodes, concept_metadata, appliable_types)

    concept_error =
      concept_metadata
      |> Enum.sort()
      |> Enum.find_value(fn
        {{@resource_type, id}, meta} -> check_resource(id, meta, known)
        {{@event_type, id}, meta} -> check_event(id, meta, known)
        {{@action_type, id}, meta} -> check_action(id, meta, known)
        _ -> nil
      end)

    case concept_error || ResourceHookRules.check_cycles(concept_metadata) do
      nil -> warn_unrounded_division(concept_metadata)
      error -> error
    end
  end

  @doc false
  # What the checks of this module (and of the keys other modules borrow,
  # such as check_applies/3) read the system through: its events,
  # resources, nodes, concepts, appliable concept types and time units.
  def known(nodes, concept_metadata, appliable_types) do
    ids = &ids_of_type(concept_metadata, &1)

    %{
      events: ids.(@event_type),
      resources: ids.(@resource_type),
      nodes: nodes,
      concepts: concept_metadata,
      appliable_types: appliable_types,
      units: TimeRules.units(concept_metadata)
    }
  end

  # Maxes and amounts must resolve to whole numbers, and `/` is fractional
  # division, so an unrounded one fails at the table at some levels (e.g.
  # half of 3 Hit Dice). A formula's result type isn't known until it's
  # evaluated, so this warns rather than fails.
  defp warn_unrounded_division(concept_metadata) do
    for {path, formula} <- Enum.sort(whole_number_formulas(concept_metadata)),
        Expression.unrounded_division?(formula) do
      Logger.warning(
        "#{path} divides outside floor/ceil/trunc: #{inspect(formula)}. `/` gives a " <>
          "fraction (3 / 2 is 1.5), and this must resolve to a whole number, so it will " <>
          "fail when the division isn't exact. Wrap the division in floor(...) or ceil(...)."
      )
    end

    :ok
  end

  defp whole_number_formulas(concept_metadata) do
    Enum.flat_map(concept_metadata, fn
      {{@resource_type, id}, meta} ->
        path = "#{@resource_type}('#{id}')"

        recoveries =
          for {event, amount} <- recoveries(meta),
              do: {"#{path}.recovers_on #{event} amount", amount}

        [{path <> ".max", meta["max"]} | recoveries]

      {{@action_type, id}, %{"restores" => %{"amount" => amount}}} ->
        [{"#{@action_type}('#{id}').restores.amount", amount}]

      {{@action_type, id}, %{"outcomes" => outcomes}} when is_list(outcomes) ->
        for {%{"restore" => %{"amount" => amount}}, n} <- Enum.with_index(outcomes, 1),
            do: {"#{@action_type}('#{id}').outcomes[#{n}].restore.amount", amount}

      _ ->
        []
    end)
    |> Enum.filter(fn {_path, formula} -> is_binary(formula) end)
  end

  @doc """
  Checks that no content contributes to the nodes the loader synthesizes
  on resources (`max`, `used`, `current`, `temporary`, `unlimited`): through a
  `contributes` entry or `metadata_contributions` (`effects`), or a
  choice's `contributes_field`.

  Those nodes hold the character's stored usage, and spending and
  restoring work from that usage, so a contribution would make what a
  character sees and what it can spend disagree. Returns `:ok` or
  `{:error, {:resource_field_contribution, message}}`.
  """
  @spec validate_contributions([Effect.t()], map()) :: :ok | {:error, term()}
  def validate_contributions(effects, concept_metadata) do
    reserved = MapSet.new(Map.values(Vocabulary.resource_fields()))

    effect_error =
      Enum.find_value(effects, fn
        %Effect{target: {@resource_type, id, field}} = effect ->
          if MapSet.member?(reserved, field),
            do: contribution_error("#{@resource_type}('#{id}').#{field}", describe_source(effect))

        _ ->
          nil
      end)

    effect_error || choice_contribution_error(concept_metadata, reserved) || :ok
  end

  defp choice_contribution_error(concept_metadata, reserved) do
    offending =
      for {{type_id, concept_id}, meta} <- Enum.sort(concept_metadata),
          {choice_id, %{"type" => @resource_type, "contributes_field" => field}} <-
            Enum.sort(Map.get(meta, "choices", %{})),
          MapSet.member?(reserved, field),
          do: {"#{type_id}('#{concept_id}').choices.#{choice_id}", field}

    case offending do
      [{source, field} | _] -> contribution_error("#{@resource_type}(...).#{field}", source)
      [] -> nil
    end
  end

  defp describe_source(%Effect{source: {type_id, concept_id}}), do: "#{type_id}('#{concept_id}')"
  defp describe_source(%Effect{source: source}), do: inspect(source)

  defp contribution_error(ref, source) do
    {:error,
     {:resource_field_contribution,
      "#{source} contributes to #{ref}, which holds the character's resource usage; " <>
        "contribute to the node its max formula reads instead"}}
  end

  @doc """
  A resource's recoveries, in declaration order: `{event_id, :full}` for a
  bare event name, `{event_id, amount}` for an `{event, amount}` entry.
  """
  @spec recoveries(map()) :: [{String.t(), recovery_amount()}]
  def recoveries(meta) do
    meta
    |> Map.get("recovers_on", [])
    |> Enum.map(fn
      event_id when is_binary(event_id) -> {event_id, :full}
      %{"event" => event_id, "amount" => amount} -> {event_id, amount}
    end)
  end

  @doc """
  The `max` and `used` node keys a resource's `current` node reads, given
  the `current` node's key.
  """
  @spec current_inputs(Effect.node_key()) :: {Effect.node_key(), Effect.node_key()}
  def current_inputs({type_id, id, _field}) do
    fields = Vocabulary.resource_fields()
    {{type_id, id, fields.max}, {type_id, id, fields.used}}
  end

  @doc """
  Whether a resource keeps its current value when its max changes
  (`keeps = "current"`), rather than its usage (`"used"`, the default).
  """
  @spec keeps_current?(map() | nil) :: boolean()
  def keeps_current?(meta), do: is_map(meta) and Map.get(meta, "keeps") == "current"

  @doc "The events that empty a resource (set its usage to its max)."
  @spec depletes_on(map()) :: [String.t()]
  def depletes_on(meta), do: Map.get(meta, "depletes_on", [])

  @doc "The events that clear a resource's temporary pool."
  @spec temporary_expires_on(map()) :: [String.t()]
  def temporary_expires_on(meta), do: Map.get(meta, "temporary_expires_on", [])

  @doc "Whether a resource can be unlimited (declares `unlimited_when`)."
  @spec can_be_unlimited?(map()) :: boolean()
  def can_be_unlimited?(meta), do: Map.has_key?(meta, "unlimited_when")

  @doc """
  Whether resource `id` is unlimited now, in a character's resolved
  nodes: its `unlimited` node (only on a resource declaring
  `unlimited_when`) is `true`, or a number other than 0, as an effect's
  `when` is.
  """
  @spec unlimited?(map(), String.t()) :: boolean()
  def unlimited?(resolved, id) do
    case resolved[{@resource_type, id, Vocabulary.resource_fields().unlimited}] do
      true -> true
      n when is_number(n) -> n != 0
      _ -> false
    end
  end

  @doc "Whether a resource has a temporary pool (`temporary = true`)."
  @spec temporary?(map()) :: boolean()
  def temporary?(meta), do: Map.get(meta, "temporary") == true

  @doc """
  How much time an event `takes`, in base units (see
  `ExTTRPGDev.RuleSystem.TimeRules`), or `nil` when it takes none.
  Assumes validated metadata.
  """
  @spec event_takes(map(), %{String.t() => pos_integer()}) :: pos_integer() | nil
  def event_takes(meta, units) do
    case Map.fetch(meta, "takes") do
      {:ok, takes} -> elem(TimeRules.parse_amount(takes, units), 1)
      :error -> nil
    end
  end

  @doc "An event's `requires` formula, or `nil` when it has none."
  @spec event_requirement(map()) :: String.t() | nil
  def event_requirement(meta), do: Map.get(meta, "requires")

  @doc """
  Parses a resource action's metadata. For an exchange, `restores` and
  `applies` are `nil` when the action doesn't declare them, and
  `restores_temporary` says whether `restores` adds to the resource's
  temporary pool (`temporary = true`). `applies` is
  the concept's key and the options
  `ExTTRPGDev.Characters.apply_concept/5` takes (`:level` or
  `:add_levels`, and `:ends_on` / `:lasts`).
  """
  @spec action(map()) :: action()
  def action(%{"roll" => roll, "outcomes" => outcomes} = meta) do
    %{
      kind: :rolled,
      roll: RolledActionRules.roll(roll),
      outcomes: RolledActionRules.outcomes(outcomes),
      during: meta["during"],
      available_when: meta["available_when"]
    }
  end

  def action(meta) do
    %{
      kind: :exchange,
      spends: {meta["spends"]["resource"], meta["spends"]["amount"]},
      restores: parse_restores(meta["restores"]),
      restores_temporary: match?(%{"temporary" => true}, meta["restores"]),
      applies: parse_applies(meta["applies"]),
      during: meta["during"],
      available_when: meta["available_when"]
    }
  end

  @doc false
  # A `{resource, amount}` table (an action's `restores`, an outcome's
  # `restore`) as a tuple.
  def parse_restores(nil), do: nil
  def parse_restores(%{"resource" => resource, "amount" => amount}), do: {resource, amount}

  @doc false
  # An `applies` table as the concept's key and apply_concept/5's options.
  def parse_applies(nil), do: nil

  def parse_applies(%{"type" => type, "id" => id} = applies) do
    opts =
      for {key, opt} <- [
            {"level", :level},
            {"add_levels", :add_levels},
            {"ends_on", :ends_on},
            {"lasts", :lasts}
          ],
          Map.has_key?(applies, key),
          do: {opt, applies[key]}

    {{type, id}, opts}
  end

  defp ids_of_type(concept_metadata, type_id),
    do: for({{^type_id, id}, _meta} <- concept_metadata, into: MapSet.new(), do: id)

  # --- Resources ---

  defp check_resource(id, meta, known) do
    path = "#{@resource_type}('#{id}')"

    check_no_contributes(path, meta, :invalid_resource) ||
      check_keeps(path, Map.get(meta, "keeps")) ||
      check_unlimited_keeps(path, meta) ||
      check_depletes_on(path, Map.get(meta, "depletes_on"), known) ||
      check_recovers_on(path, Map.get(meta, "recovers_on"), known) ||
      check_temporary_expires_on(path, meta, known) ||
      ResourceHookRules.check_hooks(path, meta, known)
  end

  defp check_keeps(_path, keeps) when keeps in [nil, "current", "used"], do: nil

  defp check_keeps(path, other) do
    resource_error(~s|#{path}.keeps must be "current" or "used", got: #{inspect(other)}|)
  end

  # Unlimited usage runs past the max, and a kept resource's usage is
  # counted again against each new max, which would cut the count.
  defp check_unlimited_keeps(path, %{"unlimited_when" => _} = meta) do
    if keeps_current?(meta),
      do: resource_error(~s|#{path}.unlimited_when can't be set with keeps = "current"|)
  end

  defp check_unlimited_keeps(_path, _meta), do: nil

  defp check_depletes_on(_path, nil, _known), do: nil

  defp check_depletes_on(path, events, known) when is_list(events) do
    path = path <> ".depletes_on"
    Enum.find_value(events, &check_event_ref(path, &1, known, :invalid_resource))
  end

  defp check_depletes_on(path, other, _known) do
    resource_error("#{path}.depletes_on must be a list of event IDs, got: #{inspect(other)}")
  end

  defp check_recovers_on(_path, nil, _known), do: nil

  defp check_recovers_on(path, entries, known) when is_list(entries) do
    Enum.find_value(entries, &check_recovery(path <> ".recovers_on", &1, known))
  end

  defp check_recovers_on(path, other, _known) do
    resource_error("#{path}.recovers_on must be a list, got: #{inspect(other)}")
  end

  defp check_recovery(path, event_id, known) when is_binary(event_id),
    do: check_event_ref(path, event_id, known, :invalid_resource)

  defp check_recovery(path, %{"event" => event_id, "amount" => amount} = entry, known)
       when map_size(entry) == 2 do
    check_event_ref(path, event_id, known, :invalid_resource) ||
      check_amount(path <> " amount", amount, known, :invalid_resource)
  end

  defp check_recovery(path, other, _known) do
    resource_error(
      "#{path} entries must be an event ID or {event, amount}, got: #{inspect(other)}"
    )
  end

  defp check_temporary_expires_on(path, meta, known) do
    case Map.get(meta, "temporary_expires_on") do
      nil ->
        nil

      events when is_list(events) ->
        if temporary?(meta) do
          path = path <> ".temporary_expires_on"
          Enum.find_value(events, &check_event_ref(path, &1, known, :invalid_resource))
        else
          resource_error(
            "#{path}.temporary_expires_on is set, but the resource has no temporary pool " <>
              "(it needs temporary = true)"
          )
        end

      other ->
        resource_error("#{path}.temporary_expires_on must be a list, got: #{inspect(other)}")
    end
  end

  # --- Events ---

  defp check_event(id, meta, known) do
    check_no_contributes("#{@event_type}('#{id}')", meta, :invalid_event) ||
      check_event_requires(id, meta, known) ||
      check_event_takes(id, meta, known)
  end

  defp check_event_takes(id, meta, known) do
    with {:ok, takes} <- Map.fetch(meta, "takes"),
         {:error, reason} <- TimeRules.parse_amount(takes, known.units) do
      event_error(TimeRules.describe_amount_error("#{@event_type}('#{id}').takes", reason))
    else
      _ -> nil
    end
  end

  defp check_event_requires(id, meta, known) do
    case Map.get(meta, "requires") do
      nil ->
        nil

      requires when is_binary(requires) ->
        check_formula("#{@event_type}('#{id}').requires", requires, known, :invalid_event)

      other ->
        event_error(
          "#{@event_type}('#{id}').requires must be a formula string, got: #{inspect(other)}"
        )
    end
  end

  # --- Resource actions ---

  @exchange_keys ~w(spends restores applies)
  @rolled_keys ~w(roll outcomes)

  defp check_action(id, meta, known) do
    path = "#{@action_type}('#{id}')"

    check_no_contributes(path, meta, :invalid_resource_action) ||
      check_shape(path, meta, known) ||
      check_available_when(path <> ".available_when", Map.get(meta, "available_when"), known) ||
      check_during(path <> ".during", Map.get(meta, "during"), known)
  end

  # An action either exchanges (spends, then restores and/or applies) or
  # rolls and applies the first matching outcome; never both.
  defp check_shape(path, meta, known) do
    case {Enum.any?(@exchange_keys, &Map.has_key?(meta, &1)),
          Enum.any?(@rolled_keys, &Map.has_key?(meta, &1))} do
      {true, true} ->
        action_error(
          "#{path} declares both an exchange (spends, restores, applies) and a roll " <>
            "(roll, outcomes); give one"
        )

      {false, false} ->
        action_error("#{path} needs spends (an exchange) or roll and outcomes (a rolled action)")

      {true, false} ->
        check_exchange(path, meta, known)

      {false, true} ->
        RolledActionRules.check(path, meta, known)
    end
  end

  defp check_exchange(path, meta, known) do
    check_spends(path <> ".spends", Map.get(meta, "spends"), known) ||
      check_outcome(path, meta) ||
      check_action_restores(path <> ".restores", Map.get(meta, "restores"), known) ||
      check_applies(path <> ".applies", Map.get(meta, "applies"), known)
  end

  # An action's restores may also say `temporary`, which an outcome's
  # restore can't, so it's checked here before the shared check.
  defp check_action_restores(path, %{"temporary" => temporary} = restores, known) do
    if is_boolean(temporary) do
      check_restores(path, Map.delete(restores, "temporary"), known) ||
        check_temporary_target(path, temporary, restores["resource"], known)
    else
      action_error("#{path}.temporary must be true or false, got: #{inspect(temporary)}")
    end
  end

  defp check_action_restores(path, restores, known), do: check_restores(path, restores, known)

  defp check_temporary_target(_path, false, _resource, _known), do: nil

  defp check_temporary_target(path, true, resource, known) do
    unless temporary?(Map.get(known.concepts, {@resource_type, resource}, %{})) do
      action_error(
        "#{path}.temporary is true, but #{@resource_type}('#{resource}') has no temporary " <>
          "pool (it needs temporary = true)"
      )
    end
  end

  defp check_available_when(_path, nil, _known), do: nil

  defp check_available_when(path, formula, known) when is_binary(formula),
    do: check_formula(path, formula, known, :invalid_resource_action)

  defp check_available_when(path, other, _known),
    do: action_error("#{path} must be a formula string, got: #{inspect(other)}")

  # An action that only spends would be a plain spend/4 under a name.
  defp check_outcome(path, meta) do
    unless Map.has_key?(meta, "restores") or Map.has_key?(meta, "applies") do
      action_error("#{path} needs restores, applies, or both")
    end
  end

  @doc false
  # Checks a `{resource, amount}` spend (an action's `spends`, an
  # outcome's `spend`): a declared resource and a positive integer.
  def check_spends(path, %{"resource" => resource, "amount" => amount} = spends, known)
      when map_size(spends) == 2 do
    if is_integer(amount) and amount >= 1,
      do: check_resource_ref(path, resource, known),
      else: action_error("#{path}.amount must be a positive integer, got: #{inspect(amount)}")
  end

  def check_spends(path, other, _known) do
    action_error("#{path} must be a table of resource and amount, got: #{inspect(other)}")
  end

  @doc false
  # Checks a `{resource, amount}` restore (an action's `restores`, an
  # outcome's `restore`): a declared resource and an amount formula.
  def check_restores(_path, nil, _known), do: nil

  def check_restores(path, %{"resource" => resource, "amount" => amount} = restores, known)
      when map_size(restores) == 2 do
    check_resource_ref(path, resource, known) ||
      check_amount(path <> ".amount", amount, known, :invalid_resource_action)
  end

  def check_restores(path, other, _known) do
    action_error("#{path} must be a table of resource and amount, got: #{inspect(other)}")
  end

  @doc false
  # Checks an `applies` table (a resource action's, or a resource hook's
  # `apply`) against the system. Returns nil or an
  # {:invalid_resource_action, message} error.
  def check_applies(_path, nil, _known), do: nil

  def check_applies(path, %{"type" => type, "id" => id} = applies, known)
      when is_binary(type) and is_binary(id) do
    extra =
      applies |> Map.keys() |> Enum.reject(&(&1 in ~w(type id level add_levels ends_on lasts)))

    cond do
      extra != [] ->
        action_error("#{path} has unknown keys: #{Enum.join(Enum.sort(extra), ", ")}")

      type not in known.appliable_types ->
        action_error(
          "#{path}.type names #{inspect(type)}, which isn't one of the system's " <>
            "appliable_concept_types"
        )

      not Map.has_key?(known.concepts, {type, id}) ->
        action_error("#{path} names #{type}('#{id}'), which isn't a declared concept")

      true ->
        check_applies_options(
          path,
          applies,
          AppliedRules.levels(known.concepts[{type, id}]),
          known
        )
    end
  end

  def check_applies(path, other, _known) do
    action_error("#{path} must be a table of type and id, got: #{inspect(other)}")
  end

  defp check_applies_options(path, applies, levels, known) do
    Enum.find_value(
      [
        fn -> check_applies_level(path, levels, applies) end,
        fn -> check_applies_ends_on(path, applies, known) end,
        fn -> check_applies_lasts(path, applies, known) end
      ],
      & &1.()
    )
  end

  defp check_applies_lasts(path, applies, known) do
    with {:ok, lasts} <- Map.fetch(applies, "lasts"),
         {:error, reason} <- TimeRules.parse_amount(lasts, known.units) do
      action_error(TimeRules.describe_amount_error(path <> ".lasts", reason))
    else
      _ -> nil
    end
  end

  defp check_applies_ends_on(path, applies, known) do
    with {:ok, ends_on} <- Map.fetch(applies, "ends_on"),
         {:error, reason} <- AppliedRules.parse_ends_on(ends_on, known.events) do
      action_error(AppliedRules.describe_ends_on_error(path <> ".ends_on", reason))
    else
      _ -> nil
    end
  end

  # The same rule applying the concept directly follows (see
  # Characters.apply_concept/5), checked at load so performing can't fail on it.
  defp check_applies_level(path, levels, applies) do
    case AppliedRules.level_change(levels, applies["level"], applies["add_levels"]) do
      {:ok, _change} ->
        nil

      {:error, :conflicting_level_options} ->
        action_error("#{path} sets level and add_levels; give one")

      {:error, :not_leveled} ->
        action_error("#{path} gives a level, but the concept has no levels")

      {:error, :level_required} ->
        action_error("#{path} needs level or add_levels: the concept has levels")

      {:error, {:invalid_level, level}} ->
        action_error(
          "#{path}.level must be an integer within 1..#{levels}, got: #{inspect(level)}"
        )

      {:error, {:invalid_add_levels, n}} ->
        action_error("#{path}.add_levels must be a non-zero integer, got: #{inspect(n)}")
    end
  end

  defp check_during(_path, nil, _known), do: nil

  defp check_during(path, events, known) when is_list(events),
    do: Enum.find_value(events, &check_event_ref(path, &1, known, :invalid_resource_action))

  defp check_during(path, other, _known),
    do: action_error("#{path} must be a list of event IDs, got: #{inspect(other)}")

  # --- Shared checks ---

  # Effects apply only while their source concept is active, and resources,
  # events and actions are never chosen, so their contributions would never
  # apply.
  defp check_no_contributes(path, meta, error) do
    if Map.has_key?(meta, "contributes") do
      {:error,
       {error,
        "#{path}.contributes would never apply: #{path} is never an active concept. " <>
          "Put the contribution on the concept that grants the resource"}}
    end
  end

  defp check_event_ref(path, event_id, known, error) do
    unless is_binary(event_id) and MapSet.member?(known.events, event_id) do
      {:error,
       {error, "#{path} names #{inspect(event_id)}, which isn't a declared #{@event_type}"}}
    end
  end

  defp check_resource_ref(path, resource_id, known) do
    unless is_binary(resource_id) and MapSet.member?(known.resources, resource_id) do
      action_error(
        "#{path}.resource names #{inspect(resource_id)}, which isn't a declared #{@resource_type}"
      )
    end
  end

  defp check_amount(_path, amount, _known, _error) when is_integer(amount) and amount >= 0,
    do: nil

  defp check_amount(path, amount, known, error) when is_binary(amount),
    do: check_formula(path, amount, known, error)

  defp check_amount(path, other, _known, error) do
    {:error,
     {error, "#{path} must be a formula string or a non-negative integer, got: #{inspect(other)}"}}
  end

  @doc false
  # Checks that a formula parses and reads only nodes that exist. It may
  # read the bare variables `known` lists under `:variables`, if any.
  # Returns nil or an {error, message} / {:undefined_ref, message} error.
  def check_formula(path, formula, known, error) do
    missing = Enum.find(Expression.extract_refs(formula), &(not Map.has_key?(known.nodes, &1)))

    case {Expression.parse(formula, Map.get(known, :variables, [])), missing} do
      {{:error, {:parse_error, message}}, _} ->
        {:error, {error, "#{path}: #{message}"}}

      {_, {type_id, concept_id, field}} ->
        {:error,
         {:undefined_ref,
          "#{type_id}('#{concept_id}').#{field} referenced but not defined (in #{path})"}}

      _ ->
        nil
    end
  end

  defp resource_error(message), do: {:error, {:invalid_resource, message}}
  defp event_error(message), do: {:error, {:invalid_event, message}}
  defp action_error(message), do: {:error, {:invalid_resource_action, message}}
end
