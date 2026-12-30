defmodule ExTTRPGDev.Characters do
  @moduledoc """
  The public API for character operations.

  This module is a thin facade: every function delegates to a submodule
  that owns a single concern —

  - `ExTTRPGDev.Characters.Store` — persistence, via a storage adapter
  - `ExTTRPGDev.Characters.Generation` — random character-building decisions
  - `ExTTRPGDev.Characters.Instantiation` — characters built from fixed values (creatures, NPCs)
  - `ExTTRPGDev.Characters.Effects` — active concepts, effect aggregation, resolved state
  - `ExTTRPGDev.Characters.Leveling` — XP and level math
  - `ExTTRPGDev.Characters.ClassLevels` — splitting the total level among classes
  - `ExTTRPGDev.Characters.Advancement` — awards and progression-choice resolution
  - `ExTTRPGDev.Characters.Progression` — pending-choice computation and slots
  - `ExTTRPGDev.Characters.Resolution` — random resolution of pending choices
  - `ExTTRPGDev.Characters.Inventory` — adding inventory items and setting their fields, within activation caps
  - `ExTTRPGDev.Characters.Preparation` — preparation-managed inventory
  - `ExTTRPGDev.Characters.Rolls` — rolls
  - `ExTTRPGDev.Characters.Resources` — table-time resources, recovery events and resource actions
  - `ExTTRPGDev.Characters.Tables` — random tables and the choices answered from them
  """
  alias ExTTRPGDev.Characters.Advancement
  alias ExTTRPGDev.Characters.AppliedConcepts
  alias ExTTRPGDev.Characters.ClassLevels
  alias ExTTRPGDev.Characters.ConceptChain
  alias ExTTRPGDev.Characters.Effects
  alias ExTTRPGDev.Characters.Generation
  alias ExTTRPGDev.Characters.Instantiation
  alias ExTTRPGDev.Characters.Inventory
  alias ExTTRPGDev.Characters.Change
  alias ExTTRPGDev.Characters.Choices
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.Characters.Leveling
  alias ExTTRPGDev.Characters.Preparation
  alias ExTTRPGDev.Characters.Progression
  alias ExTTRPGDev.Characters.Resolution
  alias ExTTRPGDev.Characters.Resources
  alias ExTTRPGDev.Characters.Rolls
  alias ExTTRPGDev.Characters.Store
  alias ExTTRPGDev.Characters.Store.FileSystem
  alias ExTTRPGDev.Characters.Tables

  @doc """
  Get the file path for a character.

  Specific to the filesystem adapter,
  `ExTTRPGDev.Characters.Store.FileSystem`: returns the path that adapter
  uses, even when a different adapter is configured. Raises `ArgumentError`
  if the slug isn't valid for that adapter (e.g. `"../x"`).
  """
  defdelegate character_file_path(character), to: FileSystem

  @doc """
  Returns a boolean as to whether the character is saved.

  ## Examples

      iex> ExTTRPGDev.Characters.character_exists?("a_character_that_almost_certainly_does_not_exist")
      false

      iex> alias ExTTRPGDev.Characters
      ExTTRPGDev.Characters
      iex> alias ExTTRPGDev.Characters.{Character, Metadata}
      [ExTTRPGDev.Characters.Character, ExTTRPGDev.Characters.Metadata]
      iex> character = %Character{name: "Doctest Character", generated_values: %{}, metadata: %Metadata{rule_system_version: "1.0.0", slug: "doctest_character_exists_example", rule_system: "none"}}
      iex> Characters.save_character!(character)
      :ok
      iex> Characters.character_exists?(character)
      true
      iex> File.rm!(Characters.character_file_path(character))
      :ok
  """
  defdelegate character_exists?(character), to: Store

  @doc """
  Saves the given character.

  Returns `:ok`, or `{:error, :already_exists}` unless `overwrite` is `true`.
  Returns `{:error, {:linked_character_system_mismatch, path}}` or
  `{:error, {:invalid_linked_character_label, path}}`, saving nothing,
  when a linked character isn't of the character's rule system or isn't
  under a string label (see
  `ExTTRPGDev.Characters.Character.check_linked_characters/1`).
  """
  defdelegate save_character(character, overwrite \\ false), to: Store

  @doc """
  Saves the given character, raising if it already exists unless
  `overwrite` is set to true.

  See `save_character/2` for the non-raising variant.

  ## Examples

      iex> alias ExTTRPGDev.Characters
      ExTTRPGDev.Characters
      iex> alias ExTTRPGDev.Characters.{Character, Metadata}
      [ExTTRPGDev.Characters.Character, ExTTRPGDev.Characters.Metadata]
      iex> character = %Character{name: "Doctest Save Character", generated_values: %{}, metadata: %Metadata{rule_system_version: "1.0.0", slug: "doctest_save_character_example", rule_system: "none"}}
      iex> Characters.save_character!(character)
      :ok
      iex> Characters.save_character!(character)
      ** (RuntimeError) Character named Doctest Save Character already exists. To overwrite, pass `overwrite` as true
      iex> Characters.save_character!(character, true)
      :ok
      iex> File.rm!(Characters.character_file_path(character))
      :ok
  """
  defdelegate save_character!(character, overwrite \\ false), to: Store

  @doc """
  Delete a saved character by slug.

  Returns `:ok` if the character was deleted, `{:error, :not_found}` if no
  character with that slug exists.
  """
  defdelegate delete_character(character_slug), to: Store

  @doc """
  List saved characters.

  Returns `{:ok, [slug, ...]}`, or `{:error, reason}` if the characters
  directory exists but cannot be listed.
  """
  defdelegate list_characters(), to: Store

  @doc """
  List saved characters, raising on failure.

  See `list_characters/0` for the non-raising variant.

  ## Examples

      iex> alias ExTTRPGDev.Characters
      ExTTRPGDev.Characters
      iex> alias ExTTRPGDev.Characters.{Character, Metadata}
      [ExTTRPGDev.Characters.Character, ExTTRPGDev.Characters.Metadata]
      iex> character = %Character{name: "Doctest List Character", generated_values: %{}, metadata: %Metadata{rule_system_version: "1.0.0", slug: "doctest_list_characters_example", rule_system: "none"}}
      iex> Characters.save_character!(character)
      :ok
      iex> "doctest_list_characters_example" in Characters.list_characters!()
      true
      iex> File.rm!(Characters.character_file_path(character))
      :ok
  """
  defdelegate list_characters!(), to: Store

  @doc """
  List the slugs of saved characters that depend on version `version` of
  rule system `rule_system`.

  A character depends on a version when it was built with that system and
  its recorded `rule_system_version` is on the same release line (see
  `ExTTRPGDev.RuleSystem.Versioning.same_release_line?/2`): after a
  non-breaking in-place update, characters built against the older version
  are running on the newer one.

  The check fails closed, because it gates whether a rule system update may
  replace content characters rely on: if any saved character can't be
  read, returns `{:error, {:unreadable_characters, [{slug, reason}, ...]}}`
  rather than reporting an incomplete list.

  Returns `{:ok, [slug, ...]}` or `{:error, reason}`.
  """
  defdelegate characters_depending_on(rule_system, version), to: Store

  @doc """
  List the slugs of saved characters built with any version of rule system
  `rule_system`, whatever version they recorded.

  Use this rather than `characters_depending_on/2` when the question is
  about the system as a whole, e.g. before removing it: a local
  (non-canonical) system serves every version requested of it, so a
  character that recorded an older version still runs on it.

  Fails closed like `characters_depending_on/2`: if any saved character
  can't be read, returns `{:error, {:unreadable_characters, [{slug, reason}, ...]}}`.

  Returns `{:ok, [slug, ...]}` or `{:error, reason}`.
  """
  defdelegate characters_depending_on(rule_system), to: Store

  @doc """
  Load a saved character.

  Returns `{:ok, character}`, `{:error, :not_found}` if no character with
  that slug exists, or `{:error, {:invalid_character_data, message}}` if
  the saved file exists but cannot be parsed as a character.
  """
  defdelegate load_character(character_slug), to: Store

  @doc """
  Load a saved character, raising on failure.

  See `load_character/1` for the non-raising variant.

  ## Examples

      iex> alias ExTTRPGDev.Characters
      ExTTRPGDev.Characters
      iex> alias ExTTRPGDev.Characters.{Character, Metadata}
      [ExTTRPGDev.Characters.Character, ExTTRPGDev.Characters.Metadata]
      iex> character = %Character{name: "Doctest Load Character", generated_values: %{}, metadata: %Metadata{rule_system_version: "1.0.0", slug: "doctest_load_character_example", rule_system: "none"}}
      iex> Characters.save_character!(character)
      :ok
      iex> Characters.load_character!("doctest_load_character_example").name
      "Doctest Load Character"
      iex> File.rm!(Characters.character_file_path(character))
      :ok
  """
  defdelegate load_character!(character_slug), to: Store

  @doc """
  Generates a random character for a system: rolls its generated values,
  picks a random root concept for each character-building choice, then makes
  the sub-choices each selected concept declares.

  Root concepts (those not referenced as sub-options of any other concept of the
  same type) are the valid top-level picks. Every root is picked before any
  sub-choice. Sub-choices are then answered one at a time, as
  `random_resolve_all/2` answers pending ones: the first pending sub-choice
  (see `pending_choices/3`, by choice id) is answered against the character
  built so far, from the options `valid_sub_choices/4` accepts, and the list
  is worked out again. So every rule a pending choice follows applies: no
  selection a same-type sibling made, only options its
  `option_available_when` allows, the choices of granted concepts once their
  grant holds. A sub-choice with no valid option left is skipped and stays
  pending. A sub-choice that rolls on a table is rolled (see
  `resolve_table_choice/5`). Progressions are left to `auto_resolve_pending/2`.

  Starting equipment of the chosen concepts goes into the inventory, as with
  `ExTTRPGDev.Characters.Character.gen_character!/2`, which raises the same way
  on a malformed spec. Raises, as `resolved_state!/2` does, when the
  character being built can't be evaluated (a system whose formulas fail).
  """
  defdelegate random_character!(system), to: Generation

  @doc """
  The decisions of a `random_character!/1`.

  The generated values its gates were evaluated against are discarded, so a
  character built from these decisions with
  `ExTTRPGDev.Characters.Character.gen_character!/2` rolls new ones. Use
  `random_character!/1` when a choice's `option_available_when` reads rolled
  values.
  """
  defdelegate random_decisions(system), to: Generation

  @doc """
  Returns the XP needed for a character to reach the next level in the given system.

  Returns `{:ok, xp_needed, next_level}` when a next level exists, or `{:error, :max_level}`
  if the character is already at the highest level defined by the system.

  Returns `{:error, :no_level_thresholds}` if the system does not define a level mapping.
  """
  defdelegate xp_to_next_level(system, character), to: Leveling

  @doc """
  Returns each class the character has levels in, with its level, in a
  system that declares a `class_concept_type`.

  The character's first level belongs to the class chosen at creation.
  Each later level belongs to the class its `level_classes` entry names,
  and levels beyond that record belong to the first class. Formulas see the
  same split through each class's `level` node (`class('fighter').level`).

  Returns `{:ok, %{class_id => level}}` (classes without levels are left
  out), or `{:error, reason}`:

  - `:class_levels_not_enabled` — the system has no `class_concept_type`
  - `{:evaluation_failed, reason}` — the character can't be evaluated

      Characters.class_levels(system, character)
      #=> {:ok, %{"barbarian" => 3, "fighter" => 1}}
  """
  defdelegate class_levels(system, character), to: ClassLevels

  @doc """
  Raises a character to its next level: adds the XP that level needs and,
  in a system with a `class_concept_type`, records which class gained it.

  Options:

  - `:class` — the class concept ID gaining the level. Defaults to the class
    chosen at creation. Must be given only in a system with class levels.

  A class the character already has can always gain a level. Taking a new
  class (multiclassing) needs the class to declare a `multiclass` table, and
  the `prerequisite` in the multiclass tables of the new class and of every
  class the character already has to be met.

  Levels the character reached without a record (e.g. through XP awards)
  are written down as the first class's, so the new entry lands at the level
  it's for. Record entries for levels above the current one are dropped.

  Returns `{:ok, updated_character}`, with freshly recomputed
  `pending_choice_slots`, or `{:error, reason}`:

  - `:max_level` / `:no_level_thresholds` — from `xp_to_next_level/2`
  - `:class_levels_not_enabled` — `:class` given in a system without class levels
  - `:no_class` — the character has no class to level
  - `{:unknown_class, id}` — no concept of the class type has that ID
  - `{:first_level_is_first_class, id}` — reaching level 1 (in a system whose
    levels start at 0) with a class other than the one chosen at creation
  - `{:not_multiclassable, id}` — a new class without a `multiclass` table
  - `{:multiclass_prerequisite_not_met, id}` — `id`'s prerequisite isn't met
  - `{:invalid_multiclass_prerequisite, id, reason}` — `id`'s prerequisite
    failed to evaluate
  - `{:evaluation_failed, reason}` — the character can't be evaluated, to
    check multiclass prerequisites or, once leveled, to recompute its
    pending choice slots

  ```elixir
  {:ok, character} = Characters.level_up(system, character, class: "fighter")
  ```
  """
  def level_up(system, character, opts \\ []),
    do: system |> ClassLevels.level_up(character, opts) |> Change.finish(system, character)

  @doc """
  Applies an award concept to a character.

  Awards are concepts of the reserved `award` type whose metadata declares a
  `value_type` (how the awarded value is obtained) and an `effect_target`
  (the node the value contributes to). Supported value types:

  - `"integer"` — the caller must supply an integer `value`
  - `"next_level_xp"` — with `value` as `nil`, the library computes the XP
    needed to reach the character's next level; an explicit `value` takes
    precedence

  Returns `{:ok, updated_character, awarded_value}` where the updated character
  carries the new effect and freshly recomputed `pending_choice_slots` (an
  award may change the character's level and thereby unlock choice slots).

  Error reasons:

  - `{:unknown_award, award_id}`
  - `{:value_required, value_type}` — the award cannot compute its own value
  - `:value_must_be_integer`
  - `{:unsupported_value_type, value_type}`
  - `:max_level` / `:no_level_thresholds` — from `xp_to_next_level/2`
  - `:missing_effect_target` / `{:invalid_effect_target, target}`
  - `{:evaluation_failed, reason}` — the awarded character can't be
    evaluated, to recompute its pending choice slots
  """
  def apply_award(system, character, award_id, value \\ nil),
    do:
      system
      |> Advancement.apply_award(character, award_id, value)
      |> Change.finish(system, character)

  @doc """
  Resolves a pending progression choice for a character.

  For selection progressions (metadata declares `type`), `selection` must be
  one of the currently valid options as computed by `pending_choices/3` —
  already-selected concepts are excluded and slot-level caps applied. The
  progression's pending choice slot (if any) is consumed, and the selected
  concept is added to the character's typed inventory when its concept type
  is configured as one (see `add_to_typed_inventory/4`).

  For value progressions (no `type`), `selection` is a free-form method label
  recorded on the decision (e.g. `"rolled"` or `"average"`) and `value` must
  be an integer contributed to the progression's `effect_target`. Value
  progressions are not validated against pending state; callers that need
  that bookkeeping drive them from `pending_choices/3` themselves.

  Returns `{:ok, updated_character}` or `{:error, reason}`:

  - `{:unknown_progression, progression_id}`
  - `{:no_pending_choice, progression_id}` — selection progression with nothing pending
  - `{:invalid_selection, selection}`
  - `:value_required` / `:value_must_be_integer`
  - `:missing_effect_target` / `{:invalid_effect_target, target}`
  - `{:inventory_error, reason}` — from `add_to_typed_inventory/4`
  - `{:evaluation_failed, reason}` — the character can't be evaluated, to
    find a selection progression's pending choice
  """
  def resolve_progression_choice(system, character, progression_id, selection, value \\ nil),
    do:
      system
      |> Advancement.resolve_progression_choice(character, progression_id, selection, value)
      |> Change.finish(system, character)

  @doc """
  Fetches the definition map of the sub-choice `choice_id` declared by the
  concept at `scope` (`{concept_type, concept_id}`).

  Raises if the concept declares no such choice.
  """
  def fetch_choice_def!(system, scope, choice_id),
    do: Advancement.fetch_choice_def!(system, scope, choice_id)

  @doc """
  Returns the currently valid selections for a concept sub-choice of
  `character`: the choice's options (see `sub_choice_options/2`) minus

  - options that set `pc_available = false`, which player-character
    building doesn't offer (a subrace only creatures have),
  - selections already made for same-type choices under the same scope
    (siblings share an exclusion pool: two skill-proficiency choices cannot
    both pick the same skill), and
  - when the choice declares `option_available_when`, the options that
    formula is false for. It is evaluated once per option against the
    character's resolved nodes, with the option bound to `option`
    (`"skill(option).proficiency == 0"` leaves out skills the character is
    already proficient in, however it became so). An option whose formula
    can't be evaluated is left out too; `pending_choices/3` reports why.

  Returns `{:ok, options}`, or `{:error, {:evaluation_failed, reason}}` when
  the choice declares `option_available_when` and the character can't be
  evaluated. A choice without it never evaluates the character.
  """
  def valid_sub_choices(system, scope, choice_def, character),
    do: Advancement.valid_sub_choices(system, scope, choice_def, character)

  @doc """
  Answers a choice on a character that's already been made, with
  `selection`: a sub-choice of a concept the character has (`scope` is
  `{concept_type, concept_id}`), or, with `scope` `nil`, a character building
  choice it's missing (`choice_id` is the building choice's concept type),
  such as one its system added after it was built.

  The selection must be one of `valid_sub_choices/4` for a sub-choice, or
  a root concept of the type (`root_concept_ids/2`) for a building choice.
  The decision is added (a building choice's as a root decision, as
  building makes it), and an item it grants for a choice with
  `grants_to = "inventory"` is added to the inventory: a character's
  inventory is built from its decisions when it's made, so a choice
  answered later would otherwise grant nothing. A building choice
  recomputes `pending_choice_slots`, since its concept can bring selection
  progressions.

  Like every change, it records kept-resource clamps and deletes the
  answers under grants it ends.

  Returns `{:ok, character, inventory_errors}`, where `inventory_errors`
  lists a malformed item spec the choice grants (see
  `ExTTRPGDev.Characters.Character.inventory_from_decisions/2`), or
  `{:error, reason}`:

  - `{:unknown_choice, scope, choice_id}` — the concept declares no such choice
  - `{:concept_not_held, scope}` — the character doesn't have the concept
    (see `has_concept?/3`)
  - `{:choice_already_made, choice_id}` — the sub-choice has all its answers:
    one per time the concept was selected
  - `{:invalid_selection, selection}` — not one of the valid options
  - `{:not_a_building_choice, type}` — no `[[character_choice]]` of that type
  - `{:building_choice_made, type}` — the character already has one
  - `{:instantiated, type}` — an instantiated character makes no building
    choices (see `missing_building_choices/2`)
  - `{:not_a_building_option, type, selection}` — not a root concept of the type
  - `{:evaluation_failed, reason}` — the character can't be evaluated

  ```elixir
  {:ok, character, []} =
    Characters.resolve_choice(system, character, {"class", "rogue"}, "skill_proficiency_1", "stealth")

  {:ok, character, []} = Characters.resolve_choice(system, character, nil, "alignment", "neutral")
  ```
  """
  def resolve_choice(system, character, scope, choice_id, selection),
    do:
      system
      |> Choices.resolve_choice(character, %Decision{
        scope: scope,
        choice: choice_id,
        selection: selection
      })
      |> Change.finish(system, character)

  @doc """
  The system's character building choices (`[[character_choice]]`) the
  character has no root decision for, required or not, in the system's
  order. A character built before its system added a building choice
  lacks it. An instantiated character (see `instantiate/3`) has none: its
  root decisions are its concept's, not a builder's.
  """
  defdelegate missing_building_choices(system, character), to: Choices

  @doc """
  The raw option list for a sub-choice definition: its declared `options`
  list, or every concept of the choice's `type` when none is declared. A
  choice that rolls on a table has no options; answer it with
  `resolve_table_choice/5`.
  """
  def sub_choice_options(system, choice_def),
    do: Advancement.sub_choice_options(system, choice_def)

  @doc """
  Returns the current preparation state for the given inventory type, one
  per concept the character prepares through: each of its spellcasting
  classes, in the SRD. See `ExTTRPGDev.Characters.Preparers` for which
  items and concepts each class owns.

  Each state is a map: the preparing `concept` (`{type_id, concept_id}`),
  its `mode`, `cap`, `eligible` pool, `always_prepared` items, currently
  `prepared` items. Each class has its own, up to its own max level
  (`max_level_field`).

  Returns `{:ok, states}`, `[]` for a character that prepares through
  nothing. A character that cannot be evaluated gives
  `{:error, {:evaluation_failed, reason}}`.
  """
  defdelegate preparation_state(system, character, type_id), to: Preparation

  @doc """
  Activates or prepares items of the given inventory type for a character.

  For preparation-managed types (e.g. spell): validates `item_ids` against the
  eligible pool and preparation cap of the concept it prepares through, then
  updates the character's inventory to reflect the new prepared state. Items
  of that concept's not in `item_ids` are deactivated or removed depending
  on the pool's management strategy; another class's items, even of the
  same concept, are left alone. Items a pool adds record the class as their
  `source`. Resources whose max that moves are handled as in `add_item/5`.

  `opts`:

  - `:class` — the id of the concept to prepare through (a class, in the
    SRD). It may be left out only when exactly one of the character's
    preparing concepts has the preparation's activation mode.

  Each item it newly activates must meet its concept's activation
  requirement for the activation field (see `add_item/5`): an item the
  preparation adds, of a concept the character had none active of, or a
  held item whose field it turns from false to true (every copy, for a
  pool that toggles held items; one it doesn't hold isn't touched, so
  isn't checked). They're checked in inventory order, and the first that
  doesn't meet it refuses the whole call (applying its `on_refused`
  consequence, if it has one, as `add_item/5` does).

  Returns `{:ok, updated_character}`, `{:refused, character, reason,
  consequence}` (see `add_item/5`), or `{:error, reason}`, which is
  `{:evaluation_failed, reason}` when the character can't be evaluated,
  or `{:requirement_not_met, concept_id, field}` and
  `{:invalid_requirement, concept_id, field, reason}` as for `add_item/5`.
  Choosing the concept to prepare through fails with `:no_preparation_class`,
  `{:not_a_preparation_class, id}`, `{:mode_not_prepared, mode}` or
  `{:preparation_class_required, ids}` (see
  `ExTTRPGDev.Characters.Preparers.choose/4`).
  """
  def activate(system, character, type_id, item_ids, opts \\ []),
    do:
      system
      |> Preparation.activate(character, type_id, %{items: item_ids, class: opts[:class]})
      |> Change.finish(system, character)

  @doc """
  Adds an item of concept `{type_id, concept_id}` to the end of the
  character's inventory, with `fields` over its type's defaults.

  A boolean field with a `max_active` cap (see "Activation caps" in
  `ExTTRPGDev.RuleSystem.InventoryRules`) that the new item has true must
  have room: fewer of the character's items of the type with it true than
  the cap, evaluated against the character.

  A field the new item has true must also meet the item's concept's
  activation requirement for it (`activation.<field>.requires`; see
  `ExTTRPGDev.RuleSystem.ActivationRules`), evaluated against the
  character before the change. It's checked after the caps: an attempt a
  cap rules out isn't made. It's checked when a field becomes true, never
  again, so an item already active stays active if the character stops
  meeting it.

  A refused attempt whose requirement declares `on_refused` still
  happened: the consequence is applied, as a resource action's `applies`
  is (see `perform/4`), and nothing else changes. The call returns
  `{:refused, character, reason, consequence}`: `character` with the
  consequence applied, `reason` as the error would be, and `consequence`
  `:applied`, or `{:not_applied, why}` with `character` unchanged when it
  couldn't be (`why` is `apply_concept/5`'s error, or a resource hook's)
  or changed nothing (`:no_change`, e.g. a level added to a concept at its
  last). Without `on_refused`, a refusal is an `{:error, reason}` that
  changes nothing.

  A resource whose max the item moves is handled as when a concept is
  applied (see `apply_concept/5`): a kept one records the clamp, and runs
  its `on_depleted` hooks when the change takes it to 0.

  Returns `{:ok, updated_character}`, `{:refused, character, reason,
  consequence}` (see the requirement above), or `{:error, reason}`:

  - `{:cap_reached, field, cap}` — `field` is already true on `cap` items
  - `{:invalid_cap, field, value}` — the cap evaluated to something other
    than a whole number, or failed to evaluate (`value` is the reason)
  - `{:requirement_not_met, concept_id, field}` — the character doesn't
    meet the requirement for setting `field` true on the item, which
    declares no `on_refused` (with one, the call returns `{:refused, ...}`)
  - `{:invalid_requirement, concept_id, field, reason}` — the requirement
    failed to evaluate, or gave neither a boolean nor a number
  - `{:evaluation_failed, reason}` — the character can't be evaluated, to
    check a cap, or can't be once changed (`reason` is the evaluator's). A
    character that can't be evaluated may still be changed into one that
    can (unequipping the item that broke it); no resource clamp is
    recorded for that change
  - `{:not_inventoriable, type_id}`, `{:unknown_field, field}` and the
    field validation errors of `ExTTRPGDev.Characters.InventoryItem.new/4`
  - a resource hook's error, as for `apply_concept/5`

  ```elixir
  {:ok, character} = Characters.add_item(system, character, "equipment", "cloak_of_protection", %{"attuned" => true})

  # Naveket only accepts a neutral wielder, and costs anyone else who
  # tries to attune it a level of exhaustion; nothing is added
  {:refused, character, {:requirement_not_met, "naveket", "attuned"}, :applied} =
    Characters.add_item(system, lawful_good, "equipment", "naveket", %{"attuned" => true})
  ```
  """
  def add_item(system, character, type_id, concept_id, fields \\ %{}),
    do:
      system
      |> Inventory.add_item(character, {type_id, concept_id}, fields)
      |> Change.finish(system, character)

  @doc """
  Sets field `field` of the character's inventory item at `index` (its
  position in `character.inventory`) to `value`.

  Setting a capped boolean field to true (see `add_item/5`) needs room
  among the character's other items of the type, and setting a field
  true must meet the item's concept's activation requirement for it, if
  it has one (see `add_item/5`). Setting it to false, or to true on an
  item that already has it true, is never refused by either: both are
  checked when a field is set, never again, so items over a cap that has
  since dropped stay as they are. Resources whose max the change
  moves are handled as in `add_item/5`.

  Returns `{:ok, updated_character}`, `{:refused, character, reason,
  consequence}` (a refused requirement with `on_refused`; see
  `add_item/5`), or `{:error, reason}`:

  - `{:no_inventory_item, index}` — no item at `index`
  - `{:cap_reached, field, cap}`, `{:invalid_cap, field, value}`,
    `{:requirement_not_met, concept_id, field}`,
    `{:invalid_requirement, concept_id, field, reason}`,
    `{:evaluation_failed, reason}` — see `add_item/5`
  - `{:unknown_field, field}` and the field validation errors of
    `ExTTRPGDev.Characters.InventoryItem.set_field/4`
  - a resource hook's error, as for `apply_concept/5`

  ```elixir
  Characters.set_item_field(system, character, 3, "attuned", true)
  #=> {:error, {:cap_reached, "attuned", 3}}
  ```
  """
  def set_item_field(system, character, index, field, value),
    do:
      system
      |> Inventory.set_item_field(character, index, {field, value})
      |> Change.finish(system, character)

  @doc """
  Adds a concept to the appropriate typed inventory when a qualifying character
  progression is resolved.

  Looks up the inventory type that lists `progression_id` in `add_on_progression`.
  If none matches, returns `{:ok, character}` unchanged.

  The initial activation value is determined by:
  1. Per-progression `auto_activate` flag (e.g. cantrips — always `true`)
  2. The `auto_activate_when` class condition (e.g. Bard `preparation_mode: "all"`)
  3. Default: `false`

  The item's `source` is the progression's `source`, when it declares one
  (see `ExTTRPGDev.RuleSystem.ProgressionRules`).

  Resources whose max the new item moves are handled as in `add_item/5`.

  Returns `{:ok, updated_character}` or `{:error, reason}`.
  """
  def add_to_typed_inventory(system, character, progression_id, concept_id),
    do:
      system
      |> Preparation.add_to_typed_inventory(character, progression_id, concept_id)
      |> Change.finish(system, character)

  @doc """
  Returns the set of active `{type_id, concept_id}` pairs for a character.

  Called as `active_concepts(system, character)`: walks the decisions tree
  starting from root decisions (scope: nil), adding each selected concept and
  recursing into any sub-choices that concept declares. A root decision with
  `apply: false` starts no walk: its concept is attributed to the character,
  not applied, so it and the concepts reached only through its choices
  contribute nothing, add nothing to the sheet's lists and have no pending
  choices. A concept reached through an applied decision too is active. In a system with class
  levels, classes the character took after its first (see `level_up/3`) are
  active too, along with their decided sub-choices, and so are the concepts
  applied to the character (see `apply_concept/5`).

  A concept an active concept grants (its `grants`; see "Grants" in
  `ExTTRPGDev.RuleSystem.GrantRules`) is active while the grant's `when`
  holds, and so are the concepts its decided sub-choices select. Telling
  whether it holds takes evaluating the character, which this does
  when the character could have a granted concept; with its resolved
  nodes at hand, use `active_concepts/3`. A character that doesn't
  evaluate has no grant that holds, so this doesn't raise.

  Called as `active_concepts(decisions, concept_metadata)`: the same walk
  from decisions alone, which can't see classes taken by multiclassing,
  applied concepts or grants.
  """
  defdelegate active_concepts(system_or_decisions, character_or_concept_metadata), to: Effects

  @doc """
  `active_concepts/2` for a character whose resolved nodes (from
  `resolved_state/2`) are at hand, so it isn't evaluated again to tell
  which grants hold.
  """
  defdelegate active_concepts(system, character, resolved), to: Effects

  @doc """
  Returns the set of `{type_id, concept_id}` pairs attributed to a
  character but not applied: the concepts of its root decisions with
  `apply: false`, and those their decided choices reach, less any that are
  active (`active_concepts/2`) through another decision.

  The character *is* such a concept (a drow creature is an elf), so a
  frontend can show it and its descriptive metadata as the character's
  identity. Its mechanics don't apply: it contributes nothing, adds
  nothing to the character's lists, grants no starting equipment and has
  no pending choices.

  Called as `attributed_concepts(system, character)` or
  `attributed_concepts(decisions, concept_metadata)`, as `active_concepts/2`.

  ```elixir
  {:ok, drow} = Characters.instantiate(system, "creature", "drow")
  MapSet.member?(Characters.attributed_concepts(system, drow), {"race", "elf"})
  #=> true
  ```
  """
  defdelegate attributed_concepts(system_or_decisions, character_or_concept_metadata),
    to: Effects

  @doc """
  Whether a character has the concept `key` (`{type_id, concept_id}`), so
  the choices it declares are the character's to answer.

  A character has every concept in `active_concepts/2`: its root choices,
  the concepts their decided sub-choices select, and classes taken by
  multiclassing, concepts applied to it (`apply_concept/5`), and concepts
  granted to it while their grants hold. It also has each concept picked through a selection
  progression (a feat from an Ability Score Improvement), with the
  concepts that concept's own decided sub-choices select. Those picks
  aren't active concepts (their `contributes` don't apply), so
  `active_concepts/2` alone leaves them out.
  """
  defdelegate has_concept?(system, character, key), to: Effects

  @doc """
  Every concept `has_concept?/3` is true for, as a set of
  `{type_id, concept_id}`, given the character's resolved nodes (from
  `resolved_state/2`): asking about many concepts evaluates the
  character once, rather than once each.
  """
  defdelegate held_concepts(system, character, resolved), to: Effects

  @doc """
  Returns a concept's metadata as it applies to a character.

  For most concepts this is the concept's metadata unchanged. For a class
  the character took after its first (see `level_up/3`), the lists the class
  grants (every metadata key a `character_list` collects, or a
  `metadata_contributions` entry expands from the class type) are those of
  its `multiclass` table, and are absent when the table leaves them out.
  Frontends displaying what a character's concepts grant should read
  metadata through this.

  `key` is `{type_id, concept_id}`; an unknown key yields `%{}`.
  """
  defdelegate concept_metadata(system, character, key), to: ClassLevels

  @doc """
  The IDs of a character's chain of concepts of `type_id`, root first: its
  root concept of the type (a race), then each concept of the type chosen
  under it (a subrace), and so on. See `ExTTRPGDev.Characters.ConceptChain`.

  ## Examples

      iex> system = ExTTRPGDev.RuleSystems.load_system!("dnd_5e_srd")
      iex> character = %ExTTRPGDev.Characters.Character{
      ...>   decisions: [
      ...>     %ExTTRPGDev.Characters.Decision{choice: "race", selection: "elf"},
      ...>     %ExTTRPGDev.Characters.Decision{scope: {"race", "elf"}, choice: "subrace", selection: "high_elf"}
      ...>   ]
      ...> }
      iex> ExTTRPGDev.Characters.concept_chain(system, character, "race")
      ["elf", "high_elf"]

  """
  defdelegate concept_chain(system, character, type_id), to: ConceptChain, as: :ids

  @doc """
  Reads a single-value field (a size) through a character's chain of
  `type_id` concepts (`concept_chain/3`): the most specific concept that
  sets it wins, so a subrace without the field has its race's value.
  Returns `{:ok, value}`, or `:error` when no concept in the chain sets it.

  ## Examples

      iex> system = ExTTRPGDev.RuleSystems.load_system!("dnd_5e_srd")
      iex> character = %ExTTRPGDev.Characters.Character{
      ...>   decisions: [
      ...>     %ExTTRPGDev.Characters.Decision{choice: "race", selection: "elf"},
      ...>     %ExTTRPGDev.Characters.Decision{scope: {"race", "elf"}, choice: "subrace", selection: "high_elf"}
      ...>   ]
      ...> }
      iex> ExTTRPGDev.Characters.chain_field(system, character, "race", "size")
      {:ok, "Medium"}

  """
  defdelegate chain_field(system, character, type_id, field), to: ConceptChain, as: :field

  @doc """
  Returns the combined effects list for a character against a system.

  Filters system-defined effects to only those whose source concept is active
  (per the character's decisions), then appends the effects of the character's
  decisions, inventory and class levels, and the character's own effects.

  Resource usage is included as stored. A resource with `keeps = "current"`
  whose max has moved since its usage was recorded needs that usage
  counted against the new max, which takes an evaluation, so evaluating
  these effects directly reads such a resource wrong. Use
  `resolved_state/2` for resource values.
  """
  defdelegate active_effects(system, character), to: Effects

  @doc """
  Computes the character's active effects and evaluates the full system DAG against them.

  Returns `{:ok, {effects, resolved}}` (see `resolved_state!/2`), or
  `{:error, {:evaluation_failed, reason}}` with the evaluator's reason when
  the character can't be evaluated. Prefer this to `resolved_state!/2`
  in any function that returns errors rather than raising.
  """
  defdelegate resolved_state(system, character), to: Effects

  @doc """
  Computes the character's active effects and evaluates the full system DAG against them.

  Returns `{effects, resolved}` where `effects` is the output of `active_effects/2`
  (with kept resources' usage counted against a moved max; see `active_effects/2`) and
  `resolved` is the node-value map from `Evaluator.evaluate!/3`. Callers that need only
  one element can discard the other.

  Raises when the character can't be evaluated.
  """
  defdelegate resolved_state!(system, character), to: Effects

  @doc """
  Makes one of the system's rolls (a concept of the `roll` type, by ID) for a
  concept of the roll's `target_type`.

  Rolls the roll's dice and adds the resolved value of its `bonus_field` (if
  declared) on the concept. The dice are either the definition's fixed `dice`
  notation or, with `dice_field`, the resolved dice value of that field on the
  concept (e.g. a `dice(...)` formula or a dice-valued mapping), or else the
  concept's metadata under that key: dice notation, or typed entries
  (`[%{"dice" => "1d8", "type" => "slashing"}]`), rolled as one part each.
  A whole number there (`"1"`) is a flat part with no dice, which a
  critical doesn't double.

  Rolls are named rather than found by the concept's type, because several
  rolls can target one type (an attack and a damage roll on a weapon).

  Returns a map with `:roll_id`, `:type_id` (the roll's target type),
  `:concept_id`, `:source` (the `{type_id, concept_id}` a `bonus_from =
  "source"` roll read its bonus from, otherwise `nil`), `:dice` (notation of the dice rolled, e.g. `"2d6+1d8+3"`),
  `:rolls` (list of individual die results), `:rolls_by_term` (the same results
  grouped by die size, as `%{dice: "2d6", rolls: [...]}` maps), `:bonus`, and
  `:total` (the dice total, including any modifier or multiplier they carry,
  plus `:bonus`), `:parts` (one `%{dice, type, rolls, total}` per part of
  the dice, `type` `nil` unless a typed entry gave one; their totals add up
  to the dice total), and `:critical`: whether the die's natural face is in
  the roll's `crit_range`, or `nil` for a roll without one.

  The roll modifiers in effect (see "Roll modifiers" in
  `ExTTRPGDev.RuleSystem.RollRules`) come from the character's active concepts
  and inventory items, for this roll and concept, where `when` and
  `target_when` hold. Those without a `situation` are applied: advantage
  and disadvantage (any of each cancel out), rerolling dice below the
  highest `reroll_below` once, raising dice below the highest
  `minimum_die`, lowering the crit range to the lowest `crit_range`, and
  rolling each `bonus_dice` / `penalty_dice` modifier's dice into the
  total. The result adds:

  - `:modifiers` — the applied ones, as `%{kind, value, source}`, `source`
    being the declaring concept's `{type_id, concept_id}`.
  - `:situational` — the others, with their `:situation` text, for the
    caller to judge. They aren't applied.
  - `:mode` — `:normal`, `:advantage` or `:disadvantage`.
  - `:dropped` — with advantage or disadvantage, the roll not kept
    (`:rolls`, `:rolls_by_term`, `:parts` and `:total`, bonus included);
    otherwise `nil`.
  - `:rerolls` — the kept roll's rerolled dice, as `%{from: face, to: face}`.
  - `:extra_dice` — one `%{kind, dice, rolls, total, source}` per dice
    modifier applied, `total` negative for `penalty_dice`. `:total` and
    the dropped roll's total include them.

  `:rolls` are the kept dice as they count (after rerolls and minimums,
  without extra dice);
  `:critical` reads the natural face, before a minimum.

  Options:

  - `critical: true` — make the roll for a critical hit another roll
    scored (a damage roll after a critical attack): its dice and every
    `bonus_dice` / `penalty_dice` modifier's dice are rolled twice over
    (`1d8` as `2d8`, Sneak Attack's dice too), and the bonus is added once.
    `:critical` reports the option given (`true` or `false`). Only for a
    roll without a `crit_range`, which decides its own.
  - `source: id` — for a roll reading its bonus from the source of the
    character's held item of the concept (`bonus_from = "source"`, a spell
    attack): the id of the source to use, needed when the character holds
    the concept from more than one (a spell learned as a bard and as a
    wizard).

  Raises if the system has no such roll, if the concept isn't one of the roll's
  target type, if the roll's dice or bonus field cannot be resolved for the
  concept, if a modifier's gate can't be evaluated, or, as `resolved_state!/2`
  does, if the character can't be evaluated. Raises
  `ArgumentError` on a `critical:` that isn't a boolean, or one given for a
  roll with a crit range, and on a `source:` that isn't a string, or one
  given for a roll that doesn't read a source. A `bonus_from = "source"`
  roll raises when the character holds no item of the concept with a
  source, holds it from several and `source:` names none of them, or
  `source:` names one it doesn't hold it from.
  """
  def roll!(system, character, roll_id, concept_id, opts \\ []),
    do: Rolls.roll!(system, character, {roll_id, concept_id}, opts)

  @doc """
  Returns the character's current and max value of every resource the
  system declares (see "Resources, events and resource actions" in
  `ExTTRPGDev.RuleSystem.ResourceRules`): `{:ok, resources}`, keyed by resource ID.

  Each value is `%{current: n, max: n}`, plus `:temporary` (the temporary
  pool, e.g. temporary hit points) for a resource with `temporary = true`,
  and `:unlimited` (a boolean: whether its `unlimited_when` holds now)
  for a resource that declares one. `current` is `max` minus what the
  character has used, never below 0, unlimited or not.

      Characters.resources(system, character)
      #=> {:ok, %{"hit_points" => %{current: 31, max: 44, temporary: 0}, "rage" => %{current: 2, max: 3}}}

  Returns `{:error, {:evaluation_failed, reason}}` when the character can't
  be evaluated.
  """
  defdelegate resources(system, character), to: Resources

  @doc """
  Returns every resource action the system declares (see "Resources,
  events and resource actions" in `ExTTRPGDev.RuleSystem.ResourceRules`),
  for a caller offering the character the actions open to it:
  `{:ok, actions}`, keyed by action ID.

  Each value is `%{available: boolean, during: events, error: reason}`:

  - `available` — `perform/4` wouldn't refuse it for the character's
    state: its `available_when` holds (or it has none) and, for an
    exchange, the character has enough of the resource it spends
    (temporary pool included) and both resources have a whole-number max
    (see "Whole-number amounts" in `ExTTRPGDev.RuleSystem.ResourceRules`).
    A rolled outcome action spends nothing up front; it needs a
    whole-number max on every resource any of its outcomes could spend or
    restore, since which outcome matches isn't known until the roll.
  - `during` — the events it may only be performed in (its `during`), or
    `nil` when it isn't limited. `available` doesn't read it: the library
    can't know which event is under way, so the caller passes it to
    `perform/4` as `:during`.
  - `error` — `nil`, or `{:invalid_action_condition, id, reason}` when
    the action's `available_when` failed to evaluate or gave neither a
    boolean nor a number. The action is then unavailable, and the error
    is what `perform/4` would return for it. Only that action is
    affected, so one broken action doesn't hide the others.

  A restore's or roll's formula isn't evaluated, so an action listed as
  available can still fail as `perform/4` describes.

      Characters.resource_actions(system, character)
      #=> {:ok, %{"death_save" => %{available: false, during: nil, error: nil},
      #=>        "spend_hit_die" => %{available: true, during: ["short_rest"], error: nil}}}

  Returns `{:error, {:evaluation_failed, reason}}` when the character
  can't be evaluated (see `spend/5`).
  """
  defdelegate resource_actions(system, character), to: Resources

  @doc """
  Spends `amount` (a non-negative integer) of a resource: taking damage,
  casting a spell, using a limited-use feature.

  A resource with a temporary pool (temporary hit points) spends that pool
  first and the resource after. Spending more than the character has
  (current plus temporary) changes nothing and returns an error, unless
  the spend is clamped. Spending an unlimited resource (its
  `unlimited_when` holds) always succeeds and adds the whole amount to
  what it has used, past its max, without touching a temporary pool or
  running hooks.

  Options:

  - `overflow: :clamp` — spending more than the character has stops the
    resource at 0 (temporary pool first) and reports what was left over,
    e.g. damage past 0 hit points. The call then returns
    `{:ok, updated_character, %{overflow: n}}`, `n` being 0 when the
    spend was affordable.

  Returns `{:ok, updated_character}` (without `:clamp`) or
  `{:error, reason}`:

  - `{:unknown_resource, id}`
  - `{:invalid_amount, amount}` — not a non-negative integer
  - `{:insufficient_resource, id, available}` — without `:clamp`
  - `{:invalid_resource_max, id, value}` — the resource's max didn't
    resolve to a non-negative integer
  - `{:invalid_option, :overflow, value}` — an `:overflow` other than
    `:clamp`
  - `{:evaluation_failed, reason}` — the character can't be evaluated
    (`reason` is the evaluator's: a rolled value it lacks, a formula that
    fails); nothing changes
  - `{:invalid_hook_condition, hook, reason}` — a resource hook's `when`
    failed to evaluate (see "Resource hooks" in
    `ExTTRPGDev.RuleSystem.ResourceHookRules`); nothing changes

  A spend that takes the resource's current value to 0 runs its
  `on_depleted` hooks, which may apply or remove concepts and change
  other resources; their `when` reads the overflow.

  ```elixir
  {:ok, character} = Characters.spend(system, character, "hit_points", 12)

  # 31 hit points left: 44 damage stops at 0 with 13 left over
  {:ok, character, %{overflow: 13}} =
    Characters.spend(system, character, "hit_points", 44, overflow: :clamp)
  ```
  """
  def spend(system, character, resource_id, amount, opts \\ []),
    do:
      system
      |> Resources.spend(character, {resource_id, amount}, opts)
      |> Change.finish(system, character)

  @doc """
  Restores `amount` (a non-negative integer) of a resource, never past its
  max: a potion of healing, *cure wounds*. Restoring never touches the
  temporary pool. An unlimited resource's restore takes `amount` off all
  it has used, which can be past its max (see `spend/5`).

  A restore that takes the resource's current value up from 0 runs its
  `on_replenished` hooks (see "Resource hooks" in
  `ExTTRPGDev.RuleSystem.ResourceHookRules`).

  Returns `{:ok, updated_character}` or `{:error, reason}`, with the same
  reasons as `spend/5` except `:insufficient_resource` and
  `:invalid_option`.
  """
  def restore(system, character, resource_id, amount),
    do:
      system
      |> Resources.restore(character, resource_id, amount)
      |> Change.finish(system, character)

  @doc """
  Sets a resource's temporary pool (temporary hit points) to `amount`. The
  new value replaces the old one rather than stacking; a caller applying
  the SRD's choice between the two passes whichever the player keeps.

  Returns `{:ok, updated_character}` or `{:error, reason}`:

  - `{:unknown_resource, id}`
  - `{:invalid_amount, amount}`
  - `{:no_temporary_pool, id}` — the resource doesn't declare `temporary = true`
  """
  def set_temporary(system, character, resource_id, amount),
    do:
      system
      |> Resources.set_temporary(character, resource_id, amount)
      |> Change.finish(system, character)

  @doc """
  Triggers an event (a short rest, a long rest, dawn, the end of the
  character's turn) and applies what follows from it automatically:

  1. Every resource whose `depletes_on` names the event is emptied: its
     usage is set to its max (its temporary pool is left alone).
  2. Every resource whose `recovers_on` names the event recovers fully, or
     by its `amount` (rolled if it's dice, and never below 0). Emptying
     comes first, so a resource that does both on one event is left with
     exactly that event's recovery, whatever was left before.
  3. Resource hooks run for the net change across steps 1 and 2 (see
     "Resource hooks" in `ExTTRPGDev.RuleSystem.ResourceHookRules`): a resource the
     event took to 0 runs `on_depleted`, one it took up from 0 runs
     `on_replenished`, and one emptied and then refilled runs neither.
     Every crossing is found before any hook runs.
  4. Resources whose `temporary_expires_on` names the event lose their
     temporary pool.
  5. Applied concepts' durations that count the event down drop by one
     (see `apply_concept/5`). A duration ends when any of its counts
     reaches 0, and a concept whose last duration ends is removed, as
     `remove_concept/4` removes it.
  6. Applied concepts still applied lose the levels their `reduced_on`
     gives for the event (exhaustion's one per long rest), and are removed
     at 0.
  7. An event that `takes` time passes it, as `pass_time/4` does, so a
     long rest that takes 8 hours ends 8-hour effects without the caller
     passing the hours as well.
  8. Concepts that steps 5–7 ended or changed record what they did to
     resources with `keeps = "current"`, as `remove_concept/4` does. A
     resource the event recovers fully is left full at its new max: a
     long rest that restores hit points and ends exhaustion leaves the
     whole raised maximum.

  The event's `requires` must hold first; if it doesn't, nothing changes.
  Every amount, and every max a resource is emptied or capped to, is
  computed from the character as it was before the event, so a hook (which
  runs after every usage change) can't change what the event does to
  another resource.

  To find which concepts ended or lost levels, compare the character's
  `applied_concepts` before and after.

  The library keeps no clock. It doesn't know how long a rest lasts or
  whether the character already had a long rest today; enforcing that is
  the caller's. A turn boundary is an event like any other: the caller
  triggers it for the character whose turn it is. Choices made during a rest (spending Hit Dice) are
  resource actions; see `perform/4`.

  Returns `{:ok, updated_character}` or `{:error, reason}`:

  - `{:unknown_event, id}`
  - `{:event_requirement_failed, id}`
  - `{:invalid_event_requirement, id, reason}` — `requires` failed to
    evaluate, or evaluated to neither a boolean nor a number
  - `{:invalid_recovery_amount, resource_id, event_id, reason}` — a
    recovery amount failed to evaluate or didn't resolve to an integer or
    dice, or the resource's max is invalid (see `spend/5`). Nothing
    recovers, not even the event's other resources. The usual cause is an
    unrounded `/` in the amount formula, which gives a fraction at some
    levels; wrap it in `floor(...)` or `ceil(...)` (see "Whole-number
    amounts" in `ExTTRPGDev.RuleSystem.ResourceRules`)
  - `{:invalid_resource_max, resource_id, value}` — a resource the event
    empties has a max that isn't a non-negative integer (see `spend/5`)
  - `{:evaluation_failed, reason}` — see `spend/5`
  - `{:invalid_hook_condition, hook, reason}` — see `spend/5`

  ```elixir
  {:ok, character} = Characters.trigger_event(system, character, "long_rest")
  ```
  """
  def trigger_event(system, character, event_id),
    do:
      system
      |> Resources.trigger_event(character, event_id)
      |> Change.finish(system, character)

  @doc """
  Performs a resource action: a single exchange that spends a fixed amount
  of one resource to restore an amount, possibly rolled, of another (e.g.
  spending a Hit Die during a short rest to regain hit points), to apply a
  concept (spending a use of Rage applies raging; see `apply_concept/5`),
  or both.

  Each call is one exchange, so a caller can let the player decide after
  each roll whether to go on.

  A rolled outcome action (one with `roll` and `outcomes`, e.g. a death
  saving throw; see "Rolled outcome actions" in
  `ExTTRPGDev.RuleSystem.RolledActionRules`) instead rolls its dice, or makes one of
  the system's rolls as `roll!/4` does, and applies the first outcome
  whose `when` holds for the roll. It returns
  `{:ok, updated_character, %{roll: natural, total: total, outcome: n, roll_result: result}}`:
  `n` is the outcome's 1-based position, or `nil` (and nothing changed)
  when none matched, and `result` is what `roll!/4` returns for a made
  roll (its modifiers, situational modifiers and mode), `nil` for dice.
  A made roll raises as `roll!/4` does when a field it reads doesn't
  resolve to dice or a number.

  An action with `available_when` is performed only while it's truthy.

  Options:

  - `:during` — the event the character is in the middle of (e.g.
    `"short_rest"`). An action that declares `during` may only be performed
    in one of those events. The library keeps no clock and can't know
    whether a rest is under way; the caller says so.

  The spend must be affordable (see `spend/5`) before anything is rolled.
  The restored amount is computed from the character as it was before the
  spend, then rolled if it's dice. A `restores` with `temporary = true`
  adds it to the resource's temporary pool instead, on top of what the pool
  holds and past the max (a created spell slot), where `set_temporary/4`
  replaces the pool. A result below 0 (a low roll with a
  negative modifier) restores nothing rather than dealing damage. The
  concept is applied as `apply_concept/5` would, with the action's `level`
  or `add_levels` for a leveled one, and its `ends_on` and `lasts` when
  it gives either. The action spends, restores and applies together, or
  changes nothing. Removing the applied concept later doesn't refund the
  spend.

  Performing an action whose concept is already applied still spends. It
  isn't refused, because re-applying starts a duration of its own (see
  `apply_concept/5`), which can keep the concept applied for longer. But
  when the new duration adds nothing (the concept has no `ends_on`, or the
  same one is already running), the use is gone for no effect: raging
  twice spends two rages. Check `type('id').applied` first when that
  matters.

  Returns `{:ok, updated_character, %{rolled: rolled, restored: restored}}`,
  where `rolled` is the sum of the dice rolled before any modifier (`nil`
  when the amount isn't dice), and `restored` is the amount restored,
  before the resource's max caps it. Both are `nil` for an action without
  `restores`. Or `{:error, reason}`:

  - `{:unknown_resource_action, id}`
  - `{:not_available_during, id, allowed, given}` — the action may only be
    performed during the events in `allowed` (its `during`), and `given`
    (the `:during` option, `nil` when left out) isn't one of them
  - `{:insufficient_resource, resource_id, available}` — the spend isn't
    affordable
  - `{:invalid_restore_amount, id, reason}` — the restored amount failed to
    evaluate, or didn't resolve to an integer or dice (usually an unrounded
    `/`; see "Whole-number amounts" in `ExTTRPGDev.RuleSystem.ResourceRules`)
  - `{:invalid_resource_max, resource_id, value}` — see `spend/5`
  - `{:evaluation_failed, reason}` — see `spend/5`
  - `{:invalid_hook_condition, hook, reason}` — see `spend/5`; the spend
    and the restore each run the hooks they trigger
  - `{:action_unavailable, id}` — the action's `available_when` is false;
    nothing is rolled
  - `{:invalid_action_condition, id, reason}` — `available_when` failed to
    evaluate, or gave neither a boolean nor a number
  - `{:invalid_roll, id, reason}` — a rolled action's `roll` formula failed
    to evaluate or didn't give dice (`{:not_dice, value}`)
  - `{:invalid_outcome_condition, id, n, reason}` — outcome `n`'s `when`
    failed to evaluate
  - an `apply_concept/5` error, for an action whose `applies` the system no
    longer allows (the load checks it, so only a system changed under the
    caller gets here)

  ```elixir
  {:ok, character, %{rolled: 7, restored: 9}} =
    Characters.perform(system, character, "spend_hit_die", during: "short_rest")

  {:ok, character, %{rolled: nil, restored: nil}} =
    Characters.perform(system, character, "rage")

  # A death save: a natural 7 matched the 4th outcome (one failure)
  {:ok, character, %{roll: 7, total: 7, outcome: 4}} =
    Characters.perform(system, character, "death_save")
  ```
  """
  def perform(system, character, action_id, opts \\ []),
    do:
      system
      |> Resources.perform(character, action_id, opts)
      |> Change.finish(system, character)

  @doc """
  Applies a concept to a character: a condition (poisoned), a state
  (raging), or a leveled concept such as exhaustion. The concept's type
  must be one of the system's `appliable_concept_types` (see
  `ExTTRPGDev.RuleSystem.RuleModule`), so a class or race can't be applied.

  While applied, the concept is active as if chosen through a decision:
  its `contributes` and metadata apply, and its decided sub-choices are
  followed. Its choices are the character's to answer while it's applied
  (see `has_concept?/3`), and those it hasn't answered are listed by
  `pending_choices/3`. Formulas read the state
  through `type('id').level` and `type('id').applied` (see "Applied
  concepts" in `ExTTRPGDev.RuleSystem.AppliedRules`).

  Options, for a concept with `levels` (it needs exactly one; a concept
  without levels takes neither):

  - `:add_levels` — levels to gain, or lose when negative (a non-zero
    integer): "gain one level of exhaustion" is `add_levels: 1`. A concept
    that isn't applied counts from 0. The result stops at `levels`, and a
    result of 0 or below removes the concept as `remove_concept/4` does.
  - `:level` — the level to set, within `1..levels`, whatever it was.

  Options for how long this application lasts, in place of the concept's
  own `ends_on` and `lasts` (see "Applied concepts" in
  `ExTTRPGDev.RuleSystem.AppliedRules`). The same condition can last differently
  by source (poisoned by a poison for an hour, by a bite until a save), so
  the caller can say. Giving either replaces the concept's whole default
  duration: what isn't given, this application doesn't have. So
  `ends_on: ["long_rest"]` on a concept that `lasts` an hour ends only on
  a long rest. Giving neither uses the concept's own.

  - `:ends_on` — a list of event IDs and `%{"event" => id, "after" => n}`
    maps, as the TOML key takes them. `[]` (or leaving it out, with
    `:lasts`) ends on no event.
  - `:lasts` — `%{"amount" => n, "unit" => id}`, an amount of one of the
    system's time units, as the TOML key takes it, counted down by
    `pass_time/4`. `nil` (or leaving it out, with `:ends_on`) isn't
    limited in time.

  Each application gets a duration of its own (an
  `ExTTRPGDev.Characters.Duration` on the applied entry), and the concept
  stays applied until the last one ends, as the SRD has it for
  conditions: "each instance of the condition has its own duration". So
  re-applying never shortens how long a concept lasts. `trigger_event/3`
  counts durations down. A duration the same as one already running, or
  any duration while one that never ends is running, changes nothing, so
  re-applying a concept without levels or `ends_on` changes nothing.
  Losing levels (a negative `:add_levels`) isn't an application and adds
  no duration; gaining or setting them is, and does.

  A concept that moves the max of a resource with `keeps = "current"` (see
  "Resources, events and resource actions" in
  `ExTTRPGDev.RuleSystem.ResourceRules`) records what's left against the new max,
  so a clamp to a lower max stays when the max comes back up, and a
  resource it takes to 0 runs its `on_depleted` hooks.

  Returns `{:ok, updated_character}` or `{:error, reason}`:

  - `{:not_appliable, type_id}` — the type isn't one of the system's
    `appliable_concept_types`
  - `{:unknown_concept, {type_id, concept_id}}`
  - `{:evaluation_failed, reason}` — see `spend/5`
  - `{:invalid_hook_condition, hook, reason}` — a hook that change ran
    (see `spend/5`)
  - `{:level_required, {type_id, concept_id}}` — the concept has `levels`
    and neither option was given
  - `{:conflicting_level_options, {type_id, concept_id}}` — both were given
  - `{:not_leveled, {type_id, concept_id}}` — an option was given for a
    concept without `levels`
  - `{:invalid_level, {type_id, concept_id}, level, levels}` — `level`
    isn't an integer within `1..levels`
  - `{:invalid_add_levels, {type_id, concept_id}, n, levels}` — `n` isn't
    a non-zero integer
  - `{:invalid_ends_on, {type_id, concept_id}, reason}` — the `:ends_on`
    given isn't a list (`{:not_a_list, value}`), has an entry that is
    neither an event ID nor an `event`/`after` map with a positive integer
    `after` (`{:invalid_entry, entry}`), or names an event the system
    doesn't declare (`{:unknown_event, id}`)
  - `{:invalid_lasts, {type_id, concept_id}, reason}` — the `:lasts` given
    isn't an amount and unit with a positive integer amount
    (`{:invalid_amount, value}`), names a unit the system doesn't declare
    (`{:unknown_time_unit, unit}`), or the system has no time units
    (`:no_time_units`)

  ```elixir
  {:ok, character} = Characters.apply_concept(system, character, "condition", "poisoned")
  {:ok, character} = Characters.apply_concept(system, character, "condition", "exhaustion", add_levels: 1)

  {:ok, character} =
    Characters.apply_concept(system, character, "condition", "poisoned",
      ends_on: [%{"event" => "turn_end", "after" => 600}]
    )
  ```
  """
  def apply_concept(system, character, type_id, concept_id, opts \\ []),
    do:
      system
      |> AppliedConcepts.apply_concept(character, {type_id, concept_id}, opts)
      |> Change.finish(system, character)

  @doc """
  The concepts applied to the character (see `apply_concept/5`), for a
  caller showing them: each an `ExTTRPGDev.Characters.AppliedConcept`.

  An entry for a concept the system no longer declares, or of a type it
  no longer lists as appliable, is left out, as it's inactive; so is a
  second entry for the same concept (only a hand-edited save has one).
  In the order they were first applied.

      Characters.applied(system, character)
      #=> [%AppliedConcept{type: "condition", id: "exhaustion", level: 2, durations: [...]}]
  """
  defdelegate applied(system, character), to: AppliedConcepts

  @doc """
  Passes time for a character: `amount` (a non-negative integer) of one
  of the system's time units (see "Time units" in
  `ExTTRPGDev.RuleSystem.TimeRules`). Every applied concept's duration that
  is limited in time loses that much (see `apply_concept/5`), in one
  step rather than one round at a time. A duration whose time runs out
  ends, and a concept whose last duration ends is removed, as
  `remove_concept/4` removes it.

  Passing time triggers no events and leaves event countdowns
  (`ends_on`) alone: the library keeps no calendar or turn order, so dawn
  or the end of a turn is the caller's to announce with
  `trigger_event/3`. A tool running combat passes 1 round each round, and
  triggers each creature's turn events itself. Resources don't recover
  over time.

  To find which concepts ended, compare the character's
  `applied_concepts` before and after. A concept ending changes kept
  resources as `remove_concept/4` does.

  Returns `{:ok, updated_character}` or `{:error, reason}`:

  - `:no_time_units` — the system declares none
  - `{:evaluation_failed, reason}` — see `spend/5`
  - `{:invalid_hook_condition, hook, reason}` — see `apply_concept/5`
  - `{:unknown_time_unit, unit}`
  - `{:invalid_amount, amount}` — not a non-negative integer

  ```elixir
  {:ok, character} = Characters.apply_concept(system, character, "condition", "raging")
  {:ok, character} = Characters.pass_time(system, character, 10, "round")
  ```
  """
  def pass_time(system, character, amount, unit),
    do:
      system
      |> AppliedConcepts.pass_time(character, amount, unit)
      |> Change.finish(system, character)

  @doc """
  Removes a concept applied with `apply_concept/5`. Removing a concept
  that isn't applied changes nothing.

  The answers to the concept's choices go with it, along with the answers
  under every concept the character had only through it, so applying the
  concept again asks its choices again (most states with a choice make it
  afresh: *hex*'s ability, *enlarge* or *reduce*). Answers under concepts
  the character still has another way are kept. Removing doesn't undo how it was
  applied: a resource spent by the `resource_action` that applied it (see
  `perform/4`) stays spent.

  A concept that moves the max of a resource with `keeps = "current"` (see
  "Resources, events and resource actions" in
  `ExTTRPGDev.RuleSystem.ResourceRules`) records what's left against the new max,
  so a clamp to a lower max stays when the max comes back up, and a
  resource it takes to 0 runs its `on_depleted` hooks.

  Returns `{:ok, updated_character}` or `{:error, reason}`:

  - `{:not_appliable, type_id}` — the type isn't one of the system's
    `appliable_concept_types`, and the concept isn't applied
  - `{:unknown_concept, {type_id, concept_id}}` — the system has no such
    concept and it isn't applied
  - `{:evaluation_failed, reason}` — see `spend/5`
  - `{:invalid_hook_condition, hook, reason}` — see `apply_concept/5`

  Both are about concepts that aren't applied: an applied entry can always
  be removed, even one for a concept the system no longer declares.

  ```elixir
  {:ok, character} = Characters.remove_concept(system, character, "condition", "raging")
  ```
  """
  def remove_concept(system, character, type_id, concept_id),
    do:
      system
      |> AppliedConcepts.remove_concept(character, {type_id, concept_id})
      |> Change.finish(system, character)

  @doc """
  Returns `{:ok, %{choices: choices, errors: errors}}`, where `choices` is the
  list of character progression choices that are currently pending or
  available.

  Each choice entry is a map with:
  - `:type` — `:pending` (required and not yet made) or `:available` (optional and currently unlocked)
  - `:id` — the progression concept id
  - `:name` — display name
  - `:effect_target` — where the resulting value should be applied (e.g. `"character_trait('max_hit_points').points"`)
  - `:roll` — the resolved roll reference (e.g. `"d8"`), or `nil` if none

  For `:pending` entries, `:count` is also included indicating how many choices remain.
  A pending sub-choice that rolls on a table also has `:table` (the table ID) and
  `:allow_custom_text`, and empty `:options`; answer it with `resolve_table_choice/5`.

  Pending sub-choices, each with `:scope_type` and `:scope_id`, come from:

  - the character's root decisions (its building choices, or a creature and
    its decisions) and the concepts their answers select, each once
    (`active_concepts/2`), whether or not a choice is `required`
  - concepts picked through a progression, once per pick
  - classes taken by multiclassing (only their `multiclass` table's choices)
  - concepts applied to the character (see `apply_concept/5`)
  - concepts granted while their grant holds

  A concept reached more than one of these ways makes its choices once.

  A pending sub-choice's `:options` are those `valid_sub_choices/4` accepts.

  `errors` reports progressions whose `required_count` or `available_when`
  expression failed to evaluate (e.g. a malformed or unresolvable formula in
  the rule system config). Each entry is `%{progression_id, field, expr, reason}`.
  A progression with an error contributes no choice entry, but every other
  progression still resolves normally — a single malformed expression never
  blocks the rest of the list. A sub-choice option whose `option_available_when`
  failed to evaluate is left out of the entry's `:options` and reported as
  `%{scope, choice_id, field, option, expr, reason}`, with `expr` the formula
  with the option bound.

  `resolved` should be the output of `Evaluator.evaluate!/3` for the character's current state.
  """
  defdelegate pending_choices(system, character, resolved), to: Progression

  @doc """
  Randomly resolves all pending progression choices earned at level 1.

  Intended to be called immediately after `Character.gen_character!/2` so that
  the returned character has no level-1 pending choices. Choices earned at higher
  levels (tracked in `pending_choice_slots`) are left untouched for manual resolution.

  - Selection progressions (cantrips, spells known) pick a random valid option.
  - Value progressions (HP) roll the associated die.
  - Sub-choices are picked randomly from their declared options, or rolled on
    their table.

  Loops until `pending_choices/3` returns no resolvable level-1 entries. A
  table choice that can't be answered (see `resolve_table_choice/5`) is left
  pending.

  Returns `{:ok, updated_character}`, or `{:error, {:evaluation_failed, reason}}`
  when the character can't be evaluated, before or after any choice.
  """
  def auto_resolve_pending(system, character),
    do: system |> Resolution.auto_resolve_pending(character) |> Change.finish(system, character)

  @doc """
  Randomly resolves all pending progression choices for a character, regardless of level.

  Returns `{:ok, updated_character, resolutions}` where `resolutions` is a list of maps
  describing each resolved choice:

  - Selection progressions: `%{name, concept_type, selection_id, rolled_value: nil, method: nil, earned_at_level}`
  - Value progressions: `%{name, concept_type: nil, selection_id: nil, rolled_value, method, earned_at_level}`
  - Sub-choices that roll on a table: as a selection, plus `text`, which is the
    rolled entry's text (with `concept_type` and `selection_id` `nil`), or
    `nil` when the entry is a concept

  Intended for the `--random-resolve` CLI flag. Choices with no available options are skipped,
  as are table choices that can't be answered (see `resolve_table_choice/5`).
  Value progressions randomly choose between "rolled" (actual dice roll) and "average" (sides/2 + 1).

  Returns `{:error, {:evaluation_failed, reason}}` when the character can't be
  evaluated, before or after any choice.
  """
  def random_resolve_all(system, character),
    do: system |> Resolution.random_resolve_all(character) |> Change.finish(system, character)

  @doc """
  Returns `{:ok, %{slots: slots, errors: errors}}`, where `slots` is the list
  of pending selection progression choice slots for a character, taking into
  account the character's current level and decisions already made.

  Each slot carries `progression_id`, `earned_at_level`, and `max_level_cap` —
  the maximum concept level that was available when that slot was unlocked.
  Decisions already made are excluded; `slots` contains only unresolved slots.

  This should be called after any change that affects character level (e.g. an XP award)
  and stored on the character so that `pending_choices/3` can filter spell options to the
  cap appropriate when each slot was earned, rather than using the current level's cap for
  all pending slots.

  Only applies to progressions whose filter includes `max_level_node`. Progressions with a
  fixed level filter (e.g. cantrips, filtered by `level = 0`) are unaffected.

  `errors` reports a `required_count`/`filter.max_level_node` expression that
  failed to evaluate for a given level, or a `module.level_node` that
  contains no node references. Each entry is
  `%{progression_id, field, expr, reason}` (`progression_id` is `nil` for a
  `module.level_node` error, since it isn't scoped to one progression). A
  progression/level with an error contributes no slot for that level, but
  every other progression and level still resolves normally.

  Returns `{:error, {:evaluation_failed, reason}}` when the character, or
  the character as it was at one of its past levels, can't be evaluated.
  """
  defdelegate compute_pending_choice_slots(system, character), to: Progression

  @doc """
  Returns the sorted concept IDs of `system` that are valid options for a
  selection progression's metadata (`meta`), given the currently active
  concepts and the character's resolved node values.

  Filters by the progression's `type`, its `filter.level`/`min_level`/
  `max_level_node` (compared with the type's `level_field`, see "Level
  fields" in `ExTTRPGDev.RuleSystem.RuleModule`), its `filter.active_in`
  and `filter.field_includes`, and each candidate concept's own `requires`
  and `pc_available` (a concept with `pc_available = false` is never an
  option).
  """
  defdelegate concept_options(meta, system, active, resolved), to: Progression

  @doc """
  Overrides the `max_level_node` binding in `resolved` with `cap` so that
  `concept_options/4` filters against the given cap rather than the current
  character level.

  Used when a `pending_choice_slots` entry carries a `max_level_cap` that
  reflects the spell level access available when the slot was earned, rather
  than the level at which the choice is ultimately made.

  Returns `resolved` unchanged when `cap` is `nil`.
  """
  defdelegate apply_slot_cap(resolved, meta, cap), to: Progression

  @doc """
  The single constructor for progression decisions: computes the next 1-based
  choice number from the decisions already made and builds the canonical
  decision map for `progression_id`.
  """
  defdelegate next_progression_decision(decisions, progression_id, selection), to: Progression

  @doc """
  Rolls on a random table (a concept of the reserved `"table"` type).

  Returns `{:ok, %{roll: roll, entry: entry}}`, where `entry` is the one the
  roll lands on: `{:text, text}`, or `{:concept, type_id, concept_id}` for an
  entry that names a concept. Returns `{:error, {:unknown_table, table_id}}`
  when the system has no such table.
  """
  defdelegate roll_table(system, table_id), to: Tables

  @doc """
  Lists a random table's rows in roll order, for picking an entry instead of
  rolling.

  Returns `{:ok, rows}`, each row `%{roll: roll, entry: entry}` (see
  `roll_table/2` for `entry`), or `{:error, {:unknown_table, table_id}}`.
  `roll` is the total that lands on the entry; the first row is the dice's
  lowest total (1 for a d8, 2 for a 2d6).
  """
  defdelegate table_rows(system, table_id), to: Tables

  @doc """
  Answers a character's choice that rolls on a table (`type = "table"`),
  declared by the concept at `scope` (`{concept_type, concept_id}`).

  `answer` is one of:

  - `:roll` — roll the table's dice
  - `{:pick, roll}` — take the entry that `roll` lands on (see `table_rows/2`)
  - `{:text, text}` — the player's own words, when the choice declares
    `allow_custom_text = true`. Surrounding whitespace is trimmed.

  A text entry, or the player's own text, is recorded as a decision with
  `text` and no `selection`. A concept entry is recorded as a selection of
  that concept, which becomes active like any chosen concept: its
  `contributes` apply and its own choices are followed.

  Returns `{:ok, character, %{roll: roll, entry: entry}}` (`roll` is `nil`
  for text; see `roll_table/2` for `entry`), or `{:error, reason}`:

  - `{:unknown_choice, scope, choice_id}`
  - `{:concept_not_held, scope}` — the character doesn't have the concept
    at `scope` (see `has_concept?/3`)
  - `{:not_a_table_choice, choice_id}` — answer it as a concept selection
  - `{:choice_already_made, choice_id}` — answered once per time its concept
    was selected (a feat picked twice answers its choices twice)
  - `{:no_table_entry, table_id, roll}` — no entry for the picked roll
  - `:custom_text_not_allowed` / `:blank_text`
  - `{:invalid_answer, answer}`

  ```elixir
  {:ok, character, %{roll: 3, entry: {:text, bond}}} =
    Characters.resolve_table_choice(system, character, {"background", "acolyte"}, "bond", :roll)
  ```
  """
  def resolve_table_choice(system, character, scope, choice_id, answer),
    do:
      system
      |> Tables.resolve_table_choice(character, scope, choice_id, answer)
      |> Change.finish(system, character)

  @doc """
  Builds a character from a concept with `fixed_values` (a creature, an
  NPC), instead of rolling one (see "Instantiable concepts" in
  `ExTTRPGDev.RuleSystem.InstanceRules`).

  The character's generated values are the concept's `fixed_values`, so
  nothing is rolled. Its root decisions are the concept itself, which
  makes the concept's `contributes` apply, followed by the concept's
  `decisions`, each keeping its `apply` (a decision with `apply = false`
  is attributed, not applied: see `attributed_concepts/2`). Inventory is
  the `starting_equipment` of the applied concepts, as for a generated
  character. The character is named after the concept,
  and its slug follows from the name; rename it before saving more than
  one.

  Returns `{:ok, character}`, or `{:error, reason}`:

  - `{:unknown_concept, {type_id, concept_id}}`
  - `{:not_instantiable, {type_id, concept_id}}` — the concept has no `fixed_values`
  - `{:invalid_starting_equipment, errors}` — see `ExTTRPGDev.Characters.Character.inventory_from_decisions/2`

  ```elixir
  {:ok, wolf} = Characters.instantiate(system, "creature", "wolf")
  Characters.resolved_state!(system, wolf)
  ```
  """
  defdelegate instantiate(system, type_id, concept_id), to: Instantiation

  @doc """
  Returns the IDs of root (non-sub) concepts of `type_id` from `concept_metadata`.

  A concept is considered a sub-concept if its ID appears in the `options` list of
  another concept's choice whose `type` matches `type_id` — for example, subclasses
  like `"berserker"` appear in `barbarian`'s `choices.subclass.options`, so they are
  excluded. Only the top-level selectable concepts (e.g. `"barbarian"`, `"wizard"`)
  are returned.

  A concept with `pc_available = false` (a creature-only race) isn't returned:
  these are the options player-character building offers.
  """
  defdelegate root_concept_ids(concept_metadata, type_id), to: Generation
end
