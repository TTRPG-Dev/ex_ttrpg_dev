defmodule ExTTRPGDev.RuleSystem.Loader do
  @moduledoc """
  Reads a rule system directory of TOML files and produces a unified data map
  ready for DAG construction.

  The output map has the shape:
  ```
  %{
    module: %RuleModule{},
    nodes: %{{type_id, concept_id, field_name} => %Node{}},
    rolling_methods: %{method_id => method_map},
    concept_metadata: %{{type_id, concept_id} => metadata_map},
    effects: [%Effect{}]
  }
  ```

  Every node formula (a `formula`, an accumulator's `base`, a mapping's
  `input`, a resource's `max`) and every contribution's `value` and `when`
  must parse, or building the graph fails with `{:invalid_formula,
  message}` naming the node or contributing concept (see
  `ExTTRPGDev.RuleSystem.FormulaRules`).

  ## Structural Vocabulary

  The library reads the following keys from `concept_metadata` values. These are
  the library's own language for interpreting concept definitions — they are *not*
  domain names from any specific rule system, and they are fixed. Keys not in this
  list are ignored by the library (but may be used by caller code).

  ### Reserved concept type IDs

  These concept type IDs have structural meaning to the library:

  - `"roll"` — concepts of this type define die rolling methods. Each must have
    `target_type` and exactly one of `dice` / `dice_field` (see below).
  - `"character_progression"` — concepts of this type define character advancement
    tables. The library uses this type ID to locate progression decisions.
  - `"award"` — concepts of this type define grantable awards applied via
    `ExTTRPGDev.Characters.apply_award/4`. Keys:
    - `"value_type"` *(string, required)* — how the awarded value is obtained:
      `"integer"` (the caller must supply an integer value) or `"next_level_xp"`
      (the library computes the XP needed to reach the character's next level;
      an explicitly supplied value takes precedence).
    - `"effect_target"` *(expression string, required)* — node key expression the
      awarded value contributes to (e.g.
      `"character_trait('experience_points').total"`).
  - `"rolling_method"` — concepts of this type define how `generated` nodes are
    rolled at character generation. Keys:
    - `"name"` *(string, optional)* — display name.
    - `"dice"` *(string, required)* — dice expression rolled for the value (e.g.
      `"4d6"`).
    - `"drop"` *(string, optional)* — `"lowest"` drops the lowest die from the
      roll. No other value is supported; anything else warns at load time and is
      ignored.
    - `"default"` *(boolean, optional)* — marks this method as the system-wide
      default for `generated` nodes that do not declare a `"method"`. Exactly one
      method should set it; multiple defaults warn at load time.
  - `"resource"`, `"event"`, `"resource_action"` — resources a character
    spends and recovers, the events that recover them, and exchanges between
    them; see "Resources, events and resource actions" below.

  ### Universal keys (any concept type)

  - `"name"` *(string, optional)* — display name; falls back to the concept ID.

  ### Wildcard contribution targets

  A `contributes` entry's `"target"` may name every concept of a type,
  `"type(*).field"`, instead of one. It contributes to that field on every
  concept of the type that has it as a node (concepts without it are
  skipped, so `equipment(*).attack_bonus` reaches weapons and not armor),
  narrowed by an optional `"filter"`: a table of plain values, each of
  which must equal the concept's metadata value under its key, or be one
  of its values when that is a list.

  ```toml
  [[fighting_style.archery.contributes]]
  target = "equipment(*).attack_bonus"
  filter = {weapon_type = "ranged"}
  value = 2
  ```

  The loader expands it into one effect per matching concept, with the
  entry's `"value"`, `"when"` and `"first_class_only"`. The load fails with
  `{:error, {:invalid_contribution, message}}` when a wildcard matches no
  concept, when a `"filter"` isn't a table of plain values, and on a
  `"filter"` with a target that isn't a wildcard.

  ### Keys on `"character_progression"` concepts

  - `"type"` *(string: concept type ID, optional)* — the concept type from which
    this progression grants choices. If absent, the progression does not produce
    pending choices.
  - `"required_count"` *(formula string, optional)* — expression evaluated against
    resolved node values; result is the number of pending choices required. If
    absent, no pending choices are produced.
  - `"available_when"` *(formula string, optional)* — expression gate; if it
    evaluates to falsy the progression's choices are not surfaced to the caller.
  - `"effect_target"` *(expression string, optional)* — node key expression (e.g.
    `"character_trait('max_hit_points').points"`) where the selected concept's value
    contributes. Used for progressions whose selection directly modifies a node.
  - `"roll_reference"` *(string `"type_id.concept_id"`, optional)* — pointer to a
    `roll` concept. Resolved at evaluation time and injected as `"roll"` on the
    metadata map. Not authored directly in TOML as `"roll"`. When `type_id`
    is the module's `class_concept_type`, the class read is the one that
    gained the level the next decision is for, taking the progression's
    decisions as one per level after the first (as per-level hit point
    rolls are): a fighter/wizard rolls the wizard's hit die for a wizard
    level.
  - `"filter"` *(map, optional)* — filters applied when presenting options from this
    progression. All subkeys are optional:
    - `"level"` *(integer)* — exact level match; mutually exclusive with
      `"min_level"` / `"max_level_node"`.
    - `"min_level"` *(integer)* — minimum level (inclusive).
    - `"max_level_node"` *(expression string)* — expression resolving to the
      maximum allowed level.
    - `"active_in"` *(`%{"field" => string, "type" => string}`)* — restricts
      options to concepts whose `field` metadata list includes at least one active
      concept of `type`.

  ### Keys on `"roll"` concepts

  - `"target_type"` *(string: concept type ID)* — the concept type this roll
    definition targets.
  - `"dice"` *(string)* — fixed dice notation (e.g. `"d8"`, `"2d6+1"`); see
    `ExTTRPGDev.RuleSystem.Dice`. Exclusive with `"dice_field"`.
  - `"dice_field"` *(string: field name)* — the field on the target concept
    holding the dice to roll. A node's resolved value is a dice value (from
    `dice(...)` or a dice-valued mapping) or dice notation. Without a node,
    the concept's metadata under that key is read: dice notation, or a list
    of typed entries `{dice = notation, type = label}` (a weapon's
    `damages = [{dice = "1d8", type = "slashing"}]`), each rolled as its
    own part. The library passes `type` through without reading it. A
    whole number in metadata (`dice = "1"`, the blowgun's "1 piercing") is
    flat damage: a part with no dice, never rerolled or doubled.
    Exclusive with `"dice"`.
  - `"bonus_field"` *(string: node field name, optional)* — the field on the target
    concept that holds a numeric roll bonus. Without it the bonus is 0.
  - `"crit_range"` *(integer, optional)* — the lowest natural face of the roll's
    die that is a critical (`20` for a natural 20). Only a roll with fixed
    `"dice"` of one die (`"1d20"`) may have one, from 1 to its sides; otherwise
    the load fails with `{:error, {:invalid_roll, message}}`. A roll without
    one reports no criticals.

  ### Roll modifiers

  `"roll_modifiers"` *(list of tables, optional, any concept type)* — changes
  to how a roll is made, rather than additions to a node, so separate from
  `contributes`. They apply to the character's rolls while the concept is
  active, or while the character carries it, for an inventory item. Each
  entry has:

  - `"roll"` *(required)* — the roll ID it affects, a list of them, or `"*"`
    for every roll the system defines.
  - `"kind"` *(required)* — one of:
    - `"advantage"` / `"disadvantage"` — no `"value"`.
    - `"reroll_below"` — rerolls each die below `"value"` once.
    - `"minimum_die"` — each die below `"value"` counts as `"value"`.
    - `"crit_range"` — lowers the roll's `"crit_range"` to `"value"`. A roll
      it names must have a `"crit_range"`; with `"*"` it affects only the
      rolls that do.
    - `"bonus_dice"` / `"penalty_dice"` — rolls `"value"`, dice notation
      (`"1d4"`), and adds it to the roll's total or takes it away (bless,
      bane). The dice are rolled once, after advantage or disadvantage
      keeps a roll; rerolls and minimums don't touch them, and they never
      make a critical. Every one in effect applies: two sources add two
      dice.

    `"value"` is a whole number of at least 1, or dice notation rolling at
    least one die for the dice kinds.

  Four optional keys narrow it, each with one job:

  - `"target"` *(concept ID or list)* — the concepts of the rolls' target
    type it affects (`"stealth"`); without it, all of them. Each must be a
    concept of every named roll's target type, so not with `"*"`.
  - `"when"` *(formula)* — a gate over the character, as on an effect. On a
    concept of an inventory type it may read `item.<field>` (`"item.equipped"`),
    for a field of that type's schema; anywhere else `item.` fails the load.
  - `"target_when"` *(formula)* — a gate evaluated for the concept being
    rolled for, bound to `target` in reference position
    (`"skill(target).proficiency >= 1"`). Checked at load for every concept
    it can be evaluated for.
  - `"situation"` *(text)* — not evaluated: a modifier with one only applies
    in a situation the caller has to judge ("against being frightened").

  `ExTTRPGDev.Characters.roll!/4` applies the modifiers in effect without a
  situation and reports the situational ones.

  Mistakes fail the load with `{:error, {:invalid_roll_modifier, message}}`:
  an unknown key, kind or roll, a missing or misplaced `"value"`, a target
  that isn't a concept of the roll's target type, or a gate that doesn't
  parse, reads a node that doesn't exist, or reads an item field the
  concept's items don't have.

  ### Keys on selectable concepts (any type eligible for selection)

  - `"level"` *(integer, optional)* — concept level used in level-range filters.
    Defaults to `0` when absent.
  - `"requires"` *(list of `%{"node" => expr, "min" => number}`, optional)* —
    prerequisites that must all be satisfied for the concept to be selectable.
    Each entry checks that `expr` evaluates to a value `>= min`.
  - `"pc_available"` *(boolean, optional)* — `false` keeps the concept out of
    what player-character building offers. Defaults to `true`. A concept
    with `pc_available = false` isn't:
    - a root option of a character-building choice
      (`ExTTRPGDev.Characters.root_concept_ids/2`, random generation);
    - an option of a concept's choice: it's left out of pending sub-choices
      and random resolution, and refused when the choice is answered
      (`ExTTRPGDev.Characters.valid_sub_choices/4`). A subrace or subclass
      only creatures have can still be listed in its parent's `options`;
    - an option of a selection progression
      (`ExTTRPGDev.Characters.concept_options/4`).

    A table entry naming such a concept is still rolled or picked: the
    author put that concept on that table, so the key doesn't filter
    entries.

    It never invalidates a decision: a saved character that selects such a
    concept still loads and evaluates, and an instantiable concept's
    `"decisions"` may select it (a creature-only race).

    The load fails with `{:invalid_pc_available, message}` when the value
    isn't a boolean, when every root concept of a character-building
    choice's type is hidden, or when every option of a choice on an offered
    concept is hidden (a choice that could never be answered). Choices on
    a hidden or instantiable concept aren't checked, since only creatures
    reach them; a concept reached only through hidden concepts should be
    marked hidden too.

  ### Keys on concepts of an inventory type

  - `"requires_field"` *(string, optional)* — one of the type's boolean item
    fields: the concept's contributions and roll modifiers apply only while
    the carrying item has it true (see "Required fields" in
    `ExTTRPGDev.RuleSystem.InventoryRules`). The load fails on a concept of
    another type, or a field that isn't one of the type's booleans. Such a
    concept may only be selected into the inventory: the load also fails on
    a choice without `grants_to = "inventory"` that offers it, a table entry
    naming it, a creature that is it or decides it, or a building choice of
    its type (any of these would make it active, its effects applying with
    no item).

  ### Keys on concepts with starting inventory

  - `"starting_equipment"` *(list of `%{"type" => type_id, "id" => concept_id,
    "fields" => map}`, optional)* — inventory items granted when this concept is
    selected at root scope (nil-scoped decision). `"fields"` is optional, and
    may not set a field with a `max_active` cap to true (the load fails).

  ### Keys on concepts with choices

  - `"choices"` *(map: string → choice_def, optional)* — named choice definitions.
    Each value is a map with:
    - `"type"` *(string: concept type ID)* — concept type to choose from.
      `"table"` makes the choice roll on a table instead (see "Random
      tables" below).
    - `"options"` *(list of strings, optional)* — explicit allowed concept IDs. If
      absent, all concepts of `type` satisfying the filter are eligible.
    - `"grants_to"` *(`"inventory"`, optional)* — if present, the selection creates
      an inventory item instead of a decision record.
    - `"name"` *(string, optional)* — display name for the choice prompt; falls
      back to the choice key.
    - `"contributes_field"` *(string, optional)* — field name on the selected
      concept to contribute a value to.
    - `"contributes_value"` *(number or string, optional)* — value contributed
      to `"contributes_field"`. A number is contributed as-is; a string is a
      formula evaluated against the resolved nodes. Any other type is rejected
      by `Graph.build/1` with `{:error, {:invalid_contributes_value, message}}`.
      Required when `"contributes_field"` is present.
    - `"option_available_when"` *(formula string, optional)* — a gate evaluated
      once per option against the character's resolved nodes, with the option
      bound to `option` in reference position: `"skill(option).proficiency == 0"`
      offers only skills the character isn't yet proficient in, whether a
      decision, a fixed `contributes` or anything else made it so. Options it is
      false for are left out of the choice's pending options and refused when
      the choice is answered. `Graph.build/1` checks it for every option (each
      bound reference must be a node) and rejects a bad one with
      `{:error, {:invalid_option_available_when, message}}`. Not allowed on a
      table choice.

  ### Class levels

  When `module.toml` declares a `class_concept_type` (see
  `ExTTRPGDev.RuleSystem.RuleModule`), the loader adds a `level` accumulator
  node, base `0`, to every concept of that type, e.g.
  `class('fighter').level`. Formulas reference a class's level through it.
  A character's level record (`ExTTRPGDev.Characters.Character`'s
  `level_classes`) contributes to it, so a class the character doesn't have
  resolves to `0`. `level` is reserved on those concepts: authoring a
  `level` node there fails the load with `{:reserved_class_level_field, ref}`.

  A class concept may declare a `"multiclass"` table governing taking it as
  a character's second or later class (see `ExTTRPGDev.Characters.level_up/3`).
  A class without one can only be a character's first class. Keys:

  - `"prerequisite"` *(formula string, optional)* — must evaluate truthy
    for a character to take the class as an additional class, and for a
    character who has the class to take any other.

  - `"choices"` *(list of choice IDs, optional)* — which of the class's own
    `choices` a character makes on taking it as an additional class (e.g.
    one skill where a first class picks two). They surface as pending
    sub-choices. Choices with `grants_to = "inventory"` are never made for
    an additional class. Defaults to none.
  - granted lists *(optional)* — a class taken as an additional class grants
    a reduced set of what it grants as a first class. Every metadata key a
    `character_list` collects, or a `metadata_contributions` entry expands
    from this type, is read from the multiclass table instead of the class
    for an additional class, and is empty when the table leaves it out
    (e.g. `armor_proficiencies = ["Light Armor"]`). See
    `ExTTRPGDev.Characters.concept_metadata/3`.

  A class taken as an additional class is active like the first: its
  `contributes` apply and its decided sub-choices are followed. An entry in
  a class's `contributes` may set `first_class_only = true` to apply only
  when the class is the character's first (e.g. saving throw proficiencies,
  or first-level hit points).

  ### Resources, events and resource actions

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
    stays full as its max moves until it first changes. Applying,
    removing or ending a concept (see
    `ExTTRPGDev.Characters.apply_concept/5`) records what it did, so a
    clamp stays when the max comes back up (10 of 13, max to 6, then back
    to 13 is 6 of 13); other changes (a level up, an ability score) are
    counted when the max is next read. A concept that takes the resource
    to 0 runs its `on_depleted` hooks, unless a hook applied or removed
    it: the load's cycle check doesn't follow that route, so it records
    the clamp and runs nothing.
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
  - `"on_depleted"`, `"on_replenished"` *(lists of tables, optional)* —
    hooks run when the resource's current value drops to 0 or rises from
    it; see "Resource hooks" below.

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
    event takes (see "Time units" below): triggering it also passes that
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
    (see "Whole-number amounts" below).
  - `"applies"` *(`{type = type_id, id = concept_id}`, optional)* — a
    concept the action applies to the character (see "Applied concepts"
    below), e.g. Rage spending a use to apply raging. `type` must be one of
    the system's `appliable_concept_types`, and the concept declared. A
    concept with `levels` needs exactly one of `add_levels = n` (a non-zero
    integer, to gain or lose levels) or `level = n` (within `1..levels`, to
    set it), as `ExTTRPGDev.Characters.apply_concept/5` takes them; one
    without levels takes neither. `ends_on` and `lasts` (as on the
    concept, see "Applied concepts" below) replace the concept's whole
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

  #### Rolled outcome actions

  Instead of `spends` (and `restores` / `applies`), an action may roll
  dice and apply the first of its outcomes that matches: a "roll, then
  tally" mechanic such as a death saving throw. Declaring both shapes, or
  neither, fails the load.

  - `"roll"` *(required)* — dice notation (`"1d20"`), a formula
    producing dice (`"dice(1, 20) + 2"`), or `{id = roll, target =
    concept}`: one of the system's `roll` concepts, made for a concept of
    its `target_type` as `ExTTRPGDev.Characters.roll!/4` makes it, with
    its bonus and the character's roll modifiers. A death saving throw
    made as the system's saving throw gets what helps every saving throw.
    The load fails on an unknown roll, a target that isn't one of its
    target type's concepts, or a target without the `dice_field` or
    `bonus_field` the roll reads.
  - `"outcomes"` *(non-empty list of tables, required)* — checked in
    order. Each has:
    - `"when"` *(formula string, required)* — the outcome applies when
      it's truthy (`"true"` for a fallback). It may read two bare
      variables: `roll`, the natural roll (the dice summed before any
      modifier; for a made roll, the kept dice after rerolls and
      minimums), and `total`, with the dice's modifier and the made
      roll's bonus. Either anywhere else is a parse error.
    - `"spend"` *(`{resource = id, amount = n}`, optional)* — a positive
      integer to spend. It stops at 0 rather than failing, so a natural 1
      counts two failures even with one left.
    - `"restore"` *(`{resource = id, amount = formula}`, optional)* — as
      an exchange's `restores`.

  `during` and `available_when` work as on an exchange. The outcome's
  spend, then its restore, run the hooks they trigger. If no outcome
  matches, nothing changes. Roll modifiers (`roll_modifiers`) apply only
  to a made roll.

  ```toml
  [resource_action.death_save]
  available_when = "resource('hit_points').current == 0"
  roll = {id = "saving_throw", target = "death"}  # or plain "1d20"
  outcomes = [                                  # first match wins
    {when = "roll == 20", restore = {resource = "hit_points", amount = 1}},
    {when = "roll == 1",  spend = {resource = "death_save_failures", amount = 2}},
    {when = "total >= 10", spend = {resource = "death_save_successes", amount = 1}},
    {when = "true",       spend = {resource = "death_save_failures", amount = 1}},
  ]
  ```

  #### Resource hooks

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

  #### Whole-number amounts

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

  #### Other checks

  The resource keys (`max`, `temporary`, `keeps`, `depletes_on`, `recovers_on`,
  `temporary_expires_on`, `on_depleted`, `on_replenished`) and resource
  action keys (`during`, `spends`, `restores`, `applies`, `outcomes`) mean
  nothing on other concept types; finding one there logs a warning, unless
  the system lists it in `custom_metadata_keys`.

  None of these concepts is ever active (they aren't chosen), so they may
  not declare `contributes`. Mistakes in these keys fail the load with
  `{:invalid_resource, message}`,
  `{:invalid_event, message}`, `{:invalid_resource_action, message}`, or
  `{:undefined_ref, message}` for a formula reading a node that doesn't
  exist.

  ### Grants

  A concept may grant other concepts while it is active: class and
  subclass features gained at a level, a racial trait's spell at 5th
  level. `"grants"` *(list, optional)* lists them, each
  `{type = type_id, id = concept_id, when = formula}`:

  ```toml
  [class.barbarian]
  grants = [
    {type = "class_feature", id = "rage", when = "class('barbarian').level >= 1"},
    {type = "class_feature", id = "extra_attack", when = "class('barbarian').level >= 5"},
  ]
  ```

  A granted concept is active while the concept granting it is active and
  the grant's `when` holds (without `when`, always while the granting
  concept is active), so its `contributes`, metadata and roll modifiers
  apply and it's listed with the character's active concepts
  (`ExTTRPGDev.Characters.active_concepts/2`). Its choices are listed by
  `ExTTRPGDev.Characters.pending_choices/3` once it is granted, and the
  concepts its decided choices select are active while it is. Grants
  nest: a granted concept's own grants hold while it is granted. When a
  grant stops holding, every `ExTTRPGDev.Characters` function that
  changes a character deletes the answers under the concept (and under
  what its choices selected), so granting it again asks them afresh; until
  then they apply nothing.

  The loader adds a `granted` accumulator, base `0`, to every granted
  concept; each grant that holds contributes 1 to it, so formulas can read
  whether a concept is granted (`class_feature('rage').granted >= 1`).
  What a granted concept brings depends on that node, and the node on what
  `when` reads, so a `when` that reads something the granted concept (or
  any concept its choices could select, or anything it grants) changes is a
  cycle, and fails the load with `{:cycle_detected, message}`.

  The load fails with `{:invalid_grants, message}` on a `grants` that
  isn't a list of tables with only `type`, `id` and `when`, on a grant of
  a concept the system doesn't define, on a `when` that isn't a formula
  string, doesn't parse or reads a node the system doesn't have, on a
  grant declared on a concept of a reserved type or an inventory type
  (neither is ever active), and on a grant of a concept of a reserved
  type, an inventory type, the system's `class_concept_type` or an
  appliable type (each is the character's another way). `granted` is
  reserved on granted concepts: authoring a node by that name fails the
  load with `{:reserved_granted_field, ref}`, and contributing to one with
  `{:granted_field_contribution, message}`.

  ### Applied concepts

  Concepts of the types a system lists in `appliable_concept_types` (see
  `ExTTRPGDev.RuleSystem.RuleModule`) can be applied to a character and
  removed again: conditions (poisoned, prone), states (raging), exhaustion.
  While applied, a concept is active like one chosen through a decision:
  its `contributes`, its metadata and its decided choices apply. See
  `ExTTRPGDev.Characters.apply_concept/5`. Keys:

  - `"levels"` *(positive integer, optional)* — the concept has levels
    `1..levels` (exhaustion's 6): applying it gains or loses levels, or
    sets one. Without
    it the concept is applied or not.
  - `"ends_on"` *(list, optional)* — the events that end the concept (see
    `"event"` above): an event ID, which ends it on the event's first
    occurrence, or `{event = id, after = n}`, which ends it on the `n`th (a
    positive integer). With several entries, whichever comes first ends it.
    It's a default: applying the concept may give another. A turn boundary
    is an event the content declares (`[event.turn_start]`), so "until the
    start of your next turn" is `ends_on = [{event = "turn_start", after = 1}]`.
    Without it the concept stays applied until removed. See
    `ExTTRPGDev.Characters.trigger_event/3`.
  - `"lasts"` *(`{amount = n, unit = id}`, optional)* — how long the
    concept lasts in time (see "Time units" below), e.g. *mage armor*'s
    `{amount = 8, unit = "hour"}`. It counts down as the caller passes
    time (`ExTTRPGDev.Characters.pass_time/4`), and is a default like
    `ends_on`. With both, whichever comes first ends the concept. Needs a
    system with time units.
  - `"reduced_on"` *(list of `{event = id, amount = n}`, optional)* — on a
    concept with `levels`, the events that lower its level by `amount` (a
    positive integer), removing it at 0: exhaustion's
    `reduced_on = [{event = "long_rest", amount = 1}]`.

  Found on a concept of any other type, these keys are ignored with a
  warning. An `ends_on` or `reduced_on` naming an event the system doesn't
  declare, or otherwise malformed, fails the load with
  `{:invalid_ends_on, message}` or `{:invalid_reduced_on, message}`, as
  does a `reduced_on` on a concept without `levels`. A `lasts` naming an
  undeclared unit, with an amount that isn't a positive integer, or in a
  system without time units fails it with `{:invalid_lasts, message}`.

  The loader adds these nodes to every concept of an appliable type, so
  formulas, including `when` conditions, can read the character's state
  (e.g. `when = "condition('exhaustion').level >= 3"`):

  - `level` — an accumulator, base `0`, that the character's applied list
    contributes to: the applied level, `1` for a concept without levels,
    and `0` when it isn't applied.
  - `applied` — `level >= 1`, a boolean.

  These field names are reserved on those concepts: authoring a node with
  one of them fails the load with `{:reserved_applied_field, ref}`, and
  contributing to one (through `contributes` or `metadata_contributions`)
  fails it with `{:applied_field_contribution, message}`. A `levels` that
  isn't a positive integer fails it with `{:invalid_levels, message}`.

  A concept of an appliable type is the character's only by being applied.
  Selecting one any other way (a choice or progression of that type, a
  table entry naming one, an instantiable concept of that type or with
  such a root decision) would make it active while its `applied` node
  reads `false` and `remove_concept/4` couldn't take it away, so it fails
  the load with `{:appliable_concept_selected, message}`.

  ### Time units

  Concepts of the reserved `"time_unit"` type are amounts of time that
  convert by ratio: a 6-second round, a 60-second minute, a 10-minute
  turn in a system that has one. Which units exist, and their ratios,
  are the system's. A system without them (Blades in the Dark, PbtA) loads
  unchanged. Keys:

  - `"equals"` *(`{amount = n, unit = id}`, optional)* — how many of
    another unit this one is, a positive integer: `[time_unit.minute]`
    with `equals = {amount = 60, unit = "second"}`.

  Exactly one unit has no `equals`: the base unit, which durations are
  counted in. Every other unit is a whole multiple of another, so every
  unit is a whole number of base units, with no fractions. Time units
  are separate from events (see `"event"` above): an event marks a moment
  the caller announces (dawn, the end of a turn), and has no length.

  A time unit is never active, so it may not declare `contributes`. A
  malformed `equals`, one naming an undeclared unit, a chain of `equals`
  that loops, or a count of base units other than one fails the load with
  `{:invalid_time_unit, message}`. `"equals"` on a concept of another type
  logs a warning, unless the system lists it in `custom_metadata_keys`.

  ### Random tables

  Concepts of the reserved `"table"` type are random tables: a
  background's personality traits, ideals, bonds and flaws, trinkets,
  madness. Keys:

  - `"dice"` *(dice notation, required)* — what to roll, e.g. `"1d8"`. No
    multiplier: a multiplied roll skips totals, so some entries could
    never come up.
  - `"entries"` *(list, required)* — one entry per possible total, in
    order from the dice's lowest total (a d8 table has 8 entries, the
    first for a 1; a 2d6 table has 11, the first for a 2). An entry is
    text, or `{type = type_id, id = concept_id}` naming a concept. Within
    one table, a concept ID may name only one type.

  ```toml
  [table.acolyte_bond]
  dice = "1d6"
  entries = ["I would die to recover an ancient relic of my faith...", "..."]
  ```

  A concept's choice rolls on a table when its `type` is `"table"`:

  - `"table"` *(string: table concept ID, required)* — the table to roll on.
  - `"allow_custom_text"` *(boolean, optional)* — the player may answer
    with their own words instead of an entry. Defaults to `false`.

  ```toml
  [background.acolyte.choices.bond]
  type = "table"
  table = "acolyte_bond"
  allow_custom_text = true
  ```

  A table choice may not have `options`, `grants_to`, `contributes_field`
  or `contributes_value`. It's answered with
  `ExTTRPGDev.Characters.resolve_table_choice/5` (roll, pick an entry, or
  write text). A text answer is stored on the character's decision
  verbatim; a concept entry is selected like any chosen concept, so its
  `contributes` apply and its own choices are followed. So a table may not
  have a concept entry that leads back to the concept rolling on it,
  whether directly or through that entry's own choices.

  `"entries"` means nothing on other concept types; finding it there logs
  a warning, unless the system lists it in `custom_metadata_keys`.
  Mistakes in a table fail the load with `{:invalid_table, message}`, and
  in a table choice with `{:invalid_table_choice, message}`.

  ### Instantiable concepts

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

  ### Note: CLI-only keys

  The following keys are consumed by `ttrpg_dev_cli`, not by this library:

  - `"hidden"` *(boolean, optional)* — omits the concept from character sheet
    display. Has no effect on DAG evaluation.
  """

  require Logger

  alias ExTTRPGDev.RuleSystem.{
    AppliedRules,
    Dice,
    Effect,
    Expression,
    GrantRules,
    InstanceRules,
    InventoryRules,
    Node,
    RuleModule,
    Source,
    Vocabulary,
    WildcardContributions
  }

  # Bound to attributes at compile time; the names are owned by
  # ExTTRPGDev.RuleSystem.Vocabulary. The MapSet is bound here rather than
  # fetched per-call because dialyzer loses MapSet's opaqueness across the
  # module boundary and rejects the cross-module value in MapSet.union/2.
  @rolling_method_type Vocabulary.rolling_method_type()
  @roll_type Vocabulary.roll_type()
  @resource_type Vocabulary.resource_type()
  @structural_metadata_keys MapSet.new(Vocabulary.structural_metadata_keys())

  @doc """
  Reads a rule system directory and builds it, returning `{:ok, data}` or
  `{:error, reason}`. Equivalent to `ExTTRPGDev.RuleSystem.Source.read/1`
  followed by `load_source/1`.
  """
  def load(path) do
    with {:ok, source} <- Source.read(path) do
      load_source(source)
    end
  end

  @doc "Reads and builds a rule system directory, raising on failure."
  def load!(path) do
    case load(path) do
      {:ok, data} -> data
      {:error, reason} -> raise "Failed to load rule system at #{path}: #{inspect(reason)}"
    end
  end

  @doc """
  Builds a rule system from already-decoded `ExTTRPGDev.RuleSystem.Source`
  data, returning `{:ok, data}` or `{:error, reason}`.
  """
  def load_source(%Source{} = source) do
    with {:ok, rule_module} <- build_module(source),
         {:ok, data} <- build_concepts(source.concepts, rule_module),
         {:ok, data} <- add_class_level_nodes(data, rule_module),
         {:ok, data} <- add_resource_nodes(data),
         {:ok, data} <- add_applied_nodes(data, rule_module),
         {:ok, data} <- GrantRules.add_granted_nodes(data),
         {:ok, data} <- WildcardContributions.expand(data),
         {:ok, inventory_rules} <- build_inventory_rules(source.inventory_rules) do
      data = expand_metadata_contributions(data, rule_module)
      warn_unknown_metadata_keys(data.concept_metadata, rule_module, inventory_rules)
      warn_misplaced_multiclass_tables(data.concept_metadata, rule_module)
      warn_misplaced_type_scoped_keys(data.concept_metadata, rule_module)
      warn_misplaced_appliable_keys(data.concept_metadata, rule_module)
      warn_uninstantiable_decisions(data.concept_metadata, rule_module)
      warn_rolling_method_issues(data)
      warn_roll_definition_issues(data.concept_metadata)
      {:ok, data |> Map.put(:module, rule_module) |> Map.put(:inventory_rules, inventory_rules)}
    end
  end

  @doc false
  # Parses just a source's module.toml (and its character-building
  # choices), without its concepts, so a caller can read a system's
  # metadata even when the rest of it doesn't load.
  def build_module(%Source{module: module_map, character_building: building}) do
    with {:ok, rule_module} <- RuleModule.from_map(module_map),
         rule_module = %{
           rule_module
           | character_building_choices: parse_character_choices(building)
         },
         :ok <- validate_class_choice(rule_module),
         :ok <- validate_appliable_types_not_chosen(rule_module) do
      {:ok, rule_module}
    else
      {:error, reason} -> {:error, {:module_parse_error, reason}}
    end
  end

  # A character's first class is its root decision for the class concept
  # type, so class levels only work when that type is chosen at creation.
  # Otherwise every class level would silently resolve to 0.
  defp validate_class_choice(%RuleModule{class_concept_type: nil}), do: :ok

  defp validate_class_choice(%RuleModule{class_concept_type: type} = rule_module) do
    if Enum.any?(rule_module.character_building_choices, &(&1.concept_type == type)),
      do: :ok,
      else: {:error, {:class_concept_type_not_a_character_choice, type}}
  end

  # A concept chosen at creation is already active through the character's
  # root decision, so applying one too would make it active twice over, and
  # removing it wouldn't take it away.
  defp validate_appliable_types_not_chosen(%RuleModule{} = rule_module) do
    chosen = MapSet.new(rule_module.character_building_choices, & &1.concept_type)

    case Enum.find(rule_module.appliable_concept_types, &MapSet.member?(chosen, &1)) do
      nil -> :ok
      type_id -> {:error, {:appliable_concept_type_is_a_character_choice, type_id}}
    end
  end

  # Each class gets a level accumulator, base 0. A character's level record
  # contributes to it (see Characters.Effects), so a class the character
  # doesn't have resolves to 0. Graph.build/1 adds the edges from the level
  # node those contributions read.
  defp add_class_level_nodes(data, %RuleModule{class_concept_type: nil}), do: {:ok, data}

  defp add_class_level_nodes(data, %RuleModule{class_concept_type: class_type}) do
    level_keys =
      for {{^class_type, id}, _meta} <- data.concept_metadata,
          do: {class_type, id, Vocabulary.class_level_field()}

    case Enum.find(level_keys, &Map.has_key?(data.nodes, &1)) do
      nil ->
        nodes = Map.new(level_keys, &{&1, %Node{type: :accumulator, base: "0"}})
        {:ok, %{data | nodes: Map.merge(data.nodes, nodes)}}

      {type_id, concept_id, field} ->
        {:error, {:reserved_class_level_field, "#{type_id}('#{concept_id}').#{field}"}}
    end
  end

  # Each resource gets a `max` formula node (from its `max` key), a `used`
  # accumulator, base 0, that a character's stored usage contributes to (see
  # Characters.Resources), a `current` formula clamping max - used at 0, and,
  # for a resource with `temporary = true`, a `temporary` accumulator fed
  # the same way. The character stores only usage, so a max that drops
  # (e.g. on level loss) lowers the current value with it, unless the
  # resource keeps its current value (`keeps`; see Characters.Resources).
  defp add_resource_nodes(data) do
    data.concept_metadata
    |> Enum.filter(fn {{type_id, _id}, _meta} -> type_id == @resource_type end)
    |> Enum.sort()
    |> Enum.reduce_while({:ok, data}, fn {{_type, id}, meta}, {:ok, data} ->
      case resource_nodes(id, meta, data.nodes) do
        {:ok, nodes} -> {:cont, {:ok, %{data | nodes: Map.merge(data.nodes, nodes)}}}
        error -> {:halt, error}
      end
    end)
  end

  defp resource_nodes(id, meta, nodes) do
    fields = Vocabulary.resource_fields()
    ref = &"#{@resource_type}('#{id}').#{&1}"

    reserved =
      Enum.find(Map.values(fields), &Map.has_key?(nodes, {@resource_type, id, &1}))

    with nil <- reserved,
         {:ok, max_formula} <- resource_max_formula(meta[fields.max], ref.(fields.max)),
         {:ok, temporary?} <- resource_temporary_flag(meta[fields.temporary], ref) do
      resource_nodes = %{
        {@resource_type, id, fields.max} => %Node{type: :formula, formula: max_formula},
        {@resource_type, id, fields.used} => %Node{type: :accumulator, base: "0"},
        {@resource_type, id, fields.current} => %Node{type: :resource_current}
      }

      if temporary? do
        {:ok,
         Map.put(resource_nodes, {@resource_type, id, fields.temporary}, %Node{
           type: :accumulator,
           base: "0"
         })}
      else
        {:ok, resource_nodes}
      end
    else
      field when is_binary(field) -> {:error, {:reserved_resource_field, ref.(field)}}
      {:error, _} = error -> error
    end
  end

  defp resource_max_formula(formula, _ref) when is_binary(formula), do: {:ok, formula}
  defp resource_max_formula(n, _ref) when is_integer(n) and n >= 0, do: {:ok, to_string(n)}

  defp resource_max_formula(other, ref) do
    {:error,
     {:invalid_resource,
      "#{ref} must be a formula string or a non-negative integer, got: #{inspect(other)}"}}
  end

  defp resource_temporary_flag(nil, _ref), do: {:ok, false}
  defp resource_temporary_flag(flag, _ref) when is_boolean(flag), do: {:ok, flag}

  defp resource_temporary_flag(other, ref) do
    {:error,
     {:invalid_resource,
      "#{ref.(Vocabulary.resource_fields().temporary)} must be true or false, got: " <>
        inspect(other)}}
  end

  # Each concept of an appliable type gets a `level` accumulator, base 0,
  # that the character's applied list contributes to (see
  # Characters.AppliedConcepts), and an `applied` formula reading it. The
  # contributions are fixed values, so `when` formulas that read these
  # nodes add no edges into the DAG beyond the formula's own.
  defp add_applied_nodes(data, rule_module) do
    types = AppliedRules.appliable_types(rule_module)

    data.concept_metadata
    |> Enum.filter(fn {{type_id, _id}, _meta} -> type_id in types end)
    |> Enum.sort()
    |> Enum.reduce_while({:ok, data}, fn {{type_id, id}, meta}, {:ok, data} ->
      case applied_nodes(type_id, id, meta, data.nodes) do
        {:ok, nodes} -> {:cont, {:ok, %{data | nodes: Map.merge(data.nodes, nodes)}}}
        error -> {:halt, error}
      end
    end)
  end

  defp applied_nodes(type_id, id, meta, nodes) do
    fields = Vocabulary.applied_fields()
    ref = &"#{type_id}('#{id}').#{&1}"
    reserved = Enum.find(Map.values(fields), &Map.has_key?(nodes, {type_id, id, &1}))

    with nil <- reserved,
         :ok <- AppliedRules.check_levels(type_id, id, meta) do
      {:ok,
       %{
         {type_id, id, fields.level} => %Node{type: :accumulator, base: "0"},
         {type_id, id, fields.applied} => %Node{
           type: :formula,
           formula: "#{ref.(fields.level)} >= 1"
         }
       }}
    else
      field when is_binary(field) -> {:error, {:reserved_applied_field, ref.(field)}}
      {:error, _} = error -> error
    end
  end

  # A system without inventory rules gets an empty default; a present but
  # invalid map must surface, not silently yield that default.
  defp build_inventory_rules(nil), do: {:ok, %InventoryRules{}}

  defp build_inventory_rules(map) do
    case InventoryRules.from_map(map) do
      {:ok, rules} -> {:ok, rules}
      {:error, reason} -> {:error, {:inventory_rules_error, reason}}
    end
  end

  defp parse_character_choices(nil), do: []

  defp parse_character_choices(map) do
    map
    |> Map.get("character_choice", [])
    |> Enum.map(fn cc ->
      %RuleModule.CharacterChoice{
        concept_type: cc["concept_type"],
        required: Map.get(cc, "required", true)
      }
    end)
  end

  defp build_concepts(concepts, rule_module) do
    type_ids = RuleModule.concept_type_ids(rule_module)
    initial = %{nodes: %{}, rolling_methods: %{}, concept_metadata: %{}, effects: []}

    with :ok <- check_concepts_are_tables(concepts, type_ids) do
      acc =
        Enum.reduce(concepts, initial, fn {_name, toml_map}, acc ->
          process_toml_map(toml_map, acc, type_ids)
        end)

      # process_concept/4 builds `effects` by prepending each concept's effects
      # (cheap: proportional to that concept's own effect count, not the
      # accumulator's), so the accumulated list is in reverse encounter order
      # until this undoes it in one pass.
      {:ok, %{acc | effects: Enum.reverse(acc.effects)}}
    end
  end

  # Each entry under a declared type must be a table ([type.id]); a value
  # such as `type.id = 5` can't be a concept, and processing it would
  # raise. Checked before processing so the error can name the file.
  # Entries under undeclared types are still skipped unchecked, as they
  # are when processing.
  defp check_concepts_are_tables(concepts, type_ids) do
    Enum.find_value(concepts, :ok, fn {file, toml_map} ->
      non_table_concept_in_file(file, toml_map, type_ids)
    end)
  end

  defp non_table_concept_in_file(file, toml_map, type_ids) do
    Enum.find_value(toml_map, fn {type_id, entries} ->
      if MapSet.member?(type_ids, type_id) and is_map(entries),
        do: non_table_concept(file, type_id, entries)
    end)
  end

  defp non_table_concept(file, type_id, entries) do
    Enum.find_value(entries, fn {concept_id, fields} ->
      if not is_map(fields), do: {:error, {:concept_not_a_table, file, type_id, concept_id}}
    end)
  end

  defp process_toml_map(toml_map, acc, type_ids) do
    Enum.reduce(toml_map, acc, fn {type_id, concepts}, acc ->
      if MapSet.member?(type_ids, type_id) and is_map(concepts) do
        process_type(type_id, concepts, acc)
      else
        acc
      end
    end)
  end

  defp process_type(@rolling_method_type, concepts, acc) do
    rolling_methods =
      Enum.reduce(concepts, acc.rolling_methods, fn {id, fields}, rm ->
        method = parse_rolling_method(fields)

        if is_nil(method.dice) do
          Logger.warning("Rolling method #{inspect(id)} is missing required field \"dice\".")
        end

        Map.put(rm, id, method)
      end)

    %{acc | rolling_methods: rolling_methods}
  end

  defp process_type(type_id, concepts, acc) do
    Enum.reduce(concepts, acc, fn {concept_id, fields}, acc ->
      process_concept(type_id, concept_id, fields, acc)
    end)
  end

  defp process_concept(type_id, concept_id, fields, acc) when is_map(fields) do
    {nodes, metadata, effects} = parse_concept_fields(type_id, concept_id, fields)

    %{
      acc
      | nodes: Map.merge(acc.nodes, nodes),
        concept_metadata: Map.put(acc.concept_metadata, {type_id, concept_id}, metadata),
        effects: Enum.reverse(effects) ++ acc.effects
    }
  end

  defp parse_concept_fields(type_id, concept_id, fields) do
    Enum.reduce(fields, {%{}, %{}, []}, fn {field_name, value}, {nodes, meta, effects} ->
      cond do
        field_name == "contributes" and is_list(value) ->
          new_effects =
            value
            |> Enum.map(&parse_effect({type_id, concept_id}, &1))
            |> Enum.reject(&is_nil/1)

          {nodes, Map.put(meta, field_name, value), effects ++ new_effects}

        node_definition?(type_id, field_name, value) ->
          {add_parsed_node(nodes, {type_id, concept_id, field_name}, value), meta, effects}

        true ->
          {nodes, Map.put(meta, field_name, value), effects}
      end
    end)
  end

  # A table with a `type` or `formula` key defines a node, except under a
  # key the library reads on that reserved concept type: those are its own
  # structural tables, whatever keys they hold. A key that is also the name
  # of a node the loader synthesizes there (a resource's `max`) stays a
  # node, so authoring one fails as a reserved field.
  defp node_definition?(type_id, field_name, value) do
    is_map(value) and (Map.has_key?(value, "type") or Map.has_key?(value, "formula")) and
      field_name not in structural_table_keys(type_id)
  end

  defp structural_table_keys(type_id) do
    synthesized = Map.values(Vocabulary.resource_fields())

    Vocabulary.type_scoped_metadata_keys()
    |> Map.get(type_id, [])
    |> Enum.reject(&(&1 in synthesized))
  end

  defp add_parsed_node(nodes, node_key, value) do
    case parse_node(value) do
      nil ->
        warn_unknown_node_type(value, node_key)
        nodes

      node ->
        warn_missing_node_fields(node, node_key)
        Map.put(nodes, node_key, node)
    end
  end

  defp parse_node(%{"type" => "generated"} = map) do
    %Node{type: :generated, method: Map.get(map, "method")}
  end

  defp parse_node(%{"type" => "accumulator"} = map) do
    %Node{type: :accumulator, base: Map.get(map, "base")}
  end

  defp parse_node(%{"type" => "mapping"} = map) do
    %Node{
      type: :mapping,
      input: Map.get(map, "input"),
      steps: parse_mapping_steps(Map.get(map, "steps"))
    }
  end

  defp parse_node(%{"formula" => formula}) do
    %Node{type: :formula, formula: formula}
  end

  # Unrecognized node definition (e.g. a typo'd "type" value with no
  # "formula" key). The caller warns and skips the node instead of this
  # clause head raising FunctionClauseError.
  defp parse_node(_), do: nil

  # A step's output may be dice notation (`[[1, "1d4"], [5, "1d6"]]`), parsed
  # here so the node resolves to a Dice value like a dice() formula would.
  # Strings that aren't dice notation are left as-is and warned about by
  # warn_missing_node_fields/2, which knows the node key.
  defp parse_mapping_steps(steps) when is_list(steps), do: Enum.map(steps, &parse_mapping_step/1)
  defp parse_mapping_steps(steps), do: steps

  defp parse_mapping_step([threshold, output]) when is_binary(output) do
    case Dice.parse(output) do
      {:ok, dice} -> [threshold, dice]
      {:error, _} -> [threshold, output]
    end
  end

  defp parse_mapping_step(step), do: step

  defp warn_unknown_node_type(value, {type_id, concept_id, field}) do
    Logger.warning(
      "Node #{inspect(field)} on #{inspect(type_id)} concept #{inspect(concept_id)} " <>
        "has unrecognized type #{inspect(value["type"])}; expected \"generated\", " <>
        "\"accumulator\", \"mapping\", or a \"formula\" key. Node skipped."
    )
  end

  defp warn_missing_node_fields(%Node{type: :mapping} = node, {type_id, concept_id, field}) do
    for {key, label} <- [{:input, "input"}, {:steps, "steps"}],
        is_nil(Map.get(node, key)) do
      Logger.warning(
        "Node #{inspect(field)} on #{inspect(type_id)} concept #{inspect(concept_id)} " <>
          "has type :mapping but is missing required field #{inspect(label)}."
      )
    end

    for [_threshold, output] <- List.wrap(node.steps), is_binary(output) do
      Logger.warning(
        "Node #{inspect(field)} on #{inspect(type_id)} concept #{inspect(concept_id)} " <>
          "has mapping step output #{inspect(output)}, which is not a number or " <>
          "dice notation (e.g. \"1d6\")."
      )
    end
  end

  defp warn_missing_node_fields(_, _), do: :ok

  # Runs after all concept files are loaded, because a generated node may
  # legitimately rely on a default rolling method defined in a different file.
  defp warn_rolling_method_issues(%{nodes: nodes, rolling_methods: methods}) do
    default_ids = for {id, method} <- methods, method.default, do: id

    if length(default_ids) > 1 do
      Logger.warning(
        "Multiple rolling methods declare default = true: " <>
          "#{default_ids |> Enum.sort() |> Enum.join(", ")}. The default is ambiguous."
      )
    end

    for {id, %{drop: drop}} <- methods, not is_nil(drop) and drop != "lowest" do
      Logger.warning(
        "Rolling method #{inspect(id)} has unsupported drop value #{inspect(drop)}; " <>
          "only \"lowest\" is supported. The drop will be ignored."
      )
    end

    for {node_key, %Node{type: :generated, method: method_id}} <- nodes do
      warn_generated_method_issue(node_key, method_id, methods, default_ids)
    end

    :ok
  end

  defp warn_generated_method_issue({type_id, concept_id, field}, nil, _methods, []) do
    Logger.warning(
      "Node #{inspect(field)} on #{inspect(type_id)} concept #{inspect(concept_id)} " <>
        "has type :generated with no \"method\", and no rolling method declares " <>
        "default = true."
    )
  end

  defp warn_generated_method_issue({type_id, concept_id, field}, method_id, methods, _defaults)
       when not is_nil(method_id) do
    unless Map.has_key?(methods, method_id) do
      Logger.warning(
        "Node #{inspect(field)} on #{inspect(type_id)} concept #{inspect(concept_id)} " <>
          "references unknown rolling method #{inspect(method_id)}."
      )
    end
  end

  defp warn_generated_method_issue(_node_key, _method_id, _methods, _defaults), do: :ok

  # A roll definition takes its dice from exactly one of `dice` (fixed
  # notation) or `dice_field` (a node on the target concept). Rolling
  # raises on either mistake; warning here surfaces it before anyone rolls.
  defp warn_roll_definition_issues(concept_metadata) do
    for {{@roll_type, id}, meta} <- concept_metadata do
      warn_roll_dice_issue(id, meta)
    end

    :ok
  end

  defp warn_roll_dice_issue(id, %{"dice" => _, "dice_field" => _}) do
    Logger.warning(
      "Roll #{inspect(id)} declares both \"dice\" and \"dice_field\"; " <>
        "it must declare exactly one."
    )
  end

  defp warn_roll_dice_issue(id, %{"dice" => notation}) do
    case Dice.parse(notation) do
      {:ok, _} -> :ok
      {:error, message} -> Logger.warning("Roll #{inspect(id)} has #{message}.")
    end
  end

  defp warn_roll_dice_issue(_id, %{"dice_field" => _}), do: :ok

  defp warn_roll_dice_issue(id, _meta) do
    Logger.warning(
      "Roll #{inspect(id)} declares neither \"dice\" nor \"dice_field\"; " <>
        "it must declare exactly one."
    )
  end

  defp parse_rolling_method(fields) do
    %{
      name: fields["name"],
      dice: fields["dice"],
      drop: fields["drop"],
      default: Map.get(fields, "default", false)
    }
  end

  defp expand_metadata_contributions(data, rule_module) do
    new_effects =
      Enum.flat_map(rule_module.metadata_contributions, fn contribution ->
        expand_contribution(data.concept_metadata, contribution, rule_module.class_concept_type)
      end)

    %{data | effects: data.effects ++ new_effects}
  end

  defp expand_contribution(concept_metadata, contribution, class_type) do
    concept_metadata
    |> Enum.filter(fn {{type, _id}, _meta} -> type == contribution.from_type end)
    |> Enum.flat_map(fn {{type, source_id}, meta} ->
      multiclass = if type == class_type, do: meta[Vocabulary.multiclass_key()]

      if is_map(multiclass) do
        # A class with a multiclass table grants its own list only as a
        # first class, and the table's (possibly absent, so empty) list as
        # an additional one.
        expand_source_values(concept_metadata, contribution, {source_id, meta, :first}) ++
          expand_source_values(
            concept_metadata,
            contribution,
            {source_id, multiclass, :additional}
          )
      else
        expand_source_values(concept_metadata, contribution, {source_id, meta, nil})
      end
    end)
  end

  defp expand_source_values(concept_metadata, contribution, {source_id, meta, class_role}) do
    # List.wrap: a scalar value (`languages = "Common"`) is treated as a
    # single-element list instead of crashing the flat_map.
    values = meta |> Map.get(contribution.from_field) |> List.wrap()

    Enum.flat_map(values, fn val ->
      targets = find_contribution_targets(concept_metadata, contribution, val)

      Enum.map(targets, fn target_id ->
        %Effect{
          source: {contribution.from_type, source_id},
          target: {contribution.to_type, target_id, contribution.to_field},
          value: contribution.value,
          when: nil,
          class_role: class_role
        }
      end)
    end)
  end

  defp find_contribution_targets(concept_metadata, contribution, val) do
    case Enum.find(contribution.label_filters, fn lf -> lf.label == val end) do
      %{filter_field: filter_field, filter_value: filter_value} ->
        concept_metadata
        |> Enum.filter(fn {{type, _id}, meta} ->
          type == contribution.to_type and Map.get(meta, filter_field) == filter_value
        end)
        |> Enum.map(fn {{_type, id}, _meta} -> id end)

      nil ->
        concept_metadata
        |> Enum.filter(fn {{type, id}, meta} ->
          type == contribution.to_type and (id == val or Map.get(meta, "name") == val)
        end)
        |> Enum.map(fn {{_type, id}, _meta} -> id end)
    end
  end

  defp warn_unknown_metadata_keys(concept_metadata, rule_module, inventory_rules) do
    allowed = build_allowed_keys(rule_module, inventory_rules)

    concept_metadata
    |> Enum.flat_map(fn {{type_id, concept_id}, meta} ->
      meta
      |> Map.keys()
      |> Enum.reject(&MapSet.member?(allowed, &1))
      |> Enum.map(&{&1, type_id, concept_id})
    end)
    |> Enum.group_by(fn {key, type_id, _concept_id} -> {key, type_id} end)
    |> Enum.sort_by(fn {{key, type_id}, _} -> {type_id, key} end)
    |> Enum.each(fn {{key, type_id}, instances} ->
      ids = instances |> Enum.map(fn {_, _, id} -> id end) |> Enum.sort()
      {shown, rest} = Enum.split(ids, 5)
      id_str = Enum.join(shown, ", ") <> if(rest == [], do: "", else: " and #{length(rest)} more")
      count = length(ids)
      noun = if count == 1, do: "concept", else: "concepts"

      Logger.warning(
        "Unknown metadata key #{inspect(key)} on #{count} #{inspect(type_id)} #{noun} " <>
          "in system #{inspect(rule_module.slug)}: #{id_str}. " <>
          "If intentional, add #{inspect(key)} to custom_metadata_keys in module.toml. " <>
          "See ExTTRPGDev.RuleSystem.Loader for the structural vocabulary."
      )
    end)
  end

  # `multiclass` is structural vocabulary, so the unknown-key warning lets
  # it through anywhere. It only means something on the class concept type,
  # though, and on any other concept it's silently ignored.
  defp warn_misplaced_multiclass_tables(concept_metadata, rule_module) do
    key = Vocabulary.multiclass_key()
    class_type = rule_module.class_concept_type

    concept_metadata
    |> Enum.filter(fn {{type_id, _id}, meta} ->
      type_id != class_type and Map.has_key?(meta, key)
    end)
    |> Enum.group_by(fn {{type_id, _id}, _meta} -> type_id end, fn {{_, id}, _} -> id end)
    |> Enum.sort()
    |> Enum.each(fn {type_id, ids} ->
      reason =
        if class_type,
          do: "only concepts of the class_concept_type #{inspect(class_type)} take one",
          else: "the system declares no class_concept_type"

      Logger.warning(
        "#{inspect(key)} table on #{inspect(type_id)} concept(s) in system " <>
          "#{inspect(rule_module.slug)}: #{ids |> Enum.sort() |> Enum.join(", ")}. " <>
          "It's ignored: #{reason}."
      )
    end)
  end

  # Structural keys such as `max` or `during` pass the unknown-key warning
  # on every concept, but the library reads them only on resources and
  # resource actions. Elsewhere they're silently ignored, so a misplaced
  # one is warned about, unless the system claims the key for its own use.
  defp warn_misplaced_type_scoped_keys(concept_metadata, rule_module) do
    custom = MapSet.new(rule_module.custom_metadata_keys)

    for {owner_type, keys} <- Vocabulary.type_scoped_metadata_keys(),
        key <- keys,
        not MapSet.member?(custom, key),
        {{type_id, id}, meta} <- concept_metadata,
        type_id != owner_type and Map.has_key?(meta, key) do
      {key, owner_type, type_id, id}
    end
    |> Enum.group_by(fn {key, owner, type_id, _id} -> {key, owner, type_id} end, &elem(&1, 3))
    |> Enum.sort()
    |> Enum.each(fn {{key, owner_type, type_id}, ids} ->
      Logger.warning(
        "#{inspect(key)} on #{inspect(type_id)} concept(s) in system " <>
          "#{inspect(rule_module.slug)}: #{ids |> Enum.sort() |> Enum.join(", ")}. " <>
          "It's ignored: only #{inspect(owner_type)} concepts read it. If intentional, " <>
          "add #{inspect(key)} to custom_metadata_keys in module.toml."
      )
    end)
  end

  # `levels`, `ends_on` and `reduced_on` are read only on concepts of an
  # appliable type; elsewhere they're silently ignored.
  defp warn_misplaced_appliable_keys(concept_metadata, rule_module) do
    types = AppliedRules.appliable_types(rule_module)

    for key <- Vocabulary.appliable_metadata_keys(),
        key not in rule_module.custom_metadata_keys,
        {{type_id, id}, meta} <- concept_metadata,
        type_id not in types and Map.has_key?(meta, key) do
      {key, type_id, id}
    end
    |> Enum.group_by(fn {key, type_id, _id} -> {key, type_id} end, &elem(&1, 2))
    |> Enum.sort()
    |> Enum.each(fn {{key, type_id}, ids} ->
      Logger.warning(
        "#{inspect(key)} on #{inspect(type_id)} concept(s) in system " <>
          "#{inspect(rule_module.slug)}: #{ids |> Enum.sort() |> Enum.join(", ")}. " <>
          "It's ignored: only concepts of an appliable_concept_types type read it. " <>
          "If intentional, add #{inspect(key)} to custom_metadata_keys in module.toml."
      )
    end)
  end

  # `decisions` is read only on a concept with `fixed_values`. Elsewhere
  # it's most likely a creature missing its fixed_values (which
  # instantiate/3 also reports), but a system may use the key for its own
  # data, so this warns rather than failing the load.
  defp warn_uninstantiable_decisions(concept_metadata, rule_module) do
    unless "decisions" in rule_module.custom_metadata_keys do
      for {{type_id, id}, meta} <- concept_metadata,
          Map.has_key?(meta, "decisions") and not InstanceRules.instantiable?(meta) do
        {type_id, id}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.each(fn {type_id, ids} ->
        Logger.warning(
          "\"decisions\" on #{inspect(type_id)} concept(s) without fixed_values in system " <>
            "#{inspect(rule_module.slug)}: #{ids |> Enum.sort() |> Enum.join(", ")}. " <>
            "It's ignored: only a concept with fixed_values reads it. If intentional, " <>
            "add \"decisions\" to custom_metadata_keys in module.toml."
        )
      end)
    end
  end

  defp build_allowed_keys(rule_module, inventory_rules) do
    from_contributions =
      Enum.flat_map(rule_module.metadata_contributions, fn mc ->
        [mc.from_field | Enum.map(mc.label_filters, & &1.filter_field)]
      end)

    [
      from_contributions,
      rule_module.custom_metadata_keys,
      extract_inventory_rules_keys(inventory_rules)
    ]
    |> Enum.concat()
    |> MapSet.new()
    |> MapSet.union(@structural_metadata_keys)
  end

  defp extract_inventory_rules_keys(%InventoryRules{types: nil}), do: []

  defp extract_inventory_rules_keys(%InventoryRules{types: types}) do
    Enum.flat_map(types, fn {_type_id, config} ->
      case config.preparation do
        nil ->
          []

        prep ->
          base = [prep.mode_field, prep.pool_field, prep.always_prepared_metadata_key]
          pool_keys = (prep.pools || %{}) |> Map.values() |> Enum.map(& &1.class_filter_field)
          Enum.filter(base ++ pool_keys, & &1)
      end
    end)
  end

  defp parse_effect(source, %{"target" => target, "value" => value} = entry) do
    case {Expression.parse_ref(target), WildcardContributions.parse_target(target)} do
      # Expanded once every concept and node is known (see
      # WildcardContributions.expand/1).
      {:error, {:ok, _type_and_field}} ->
        nil

      {{:ok, ref}, _not_wildcard} ->
        %Effect{
          source: source,
          target: ref,
          value: value,
          when: Map.get(entry, "when"),
          class_role: if(Map.get(entry, "first_class_only") == true, do: :first)
        }

      {:error, :error} ->
        {source_type, source_id} = source

        Logger.warning(
          "Contribution on #{inspect(source_type)} concept #{inspect(source_id)} has " <>
            "unparseable target #{inspect(target)}; expected \"type('id').field\" or \"type(*).field\". " <>
            "Effect skipped."
        )

        nil
    end
  end

  defp parse_effect({source_type, source_id}, entry) do
    Logger.warning(
      "Contribution on #{inspect(source_type)} concept #{inspect(source_id)} is missing " <>
        "required key(s) \"target\" and/or \"value\": #{inspect(entry)}. Effect skipped."
    )

    nil
  end
end
