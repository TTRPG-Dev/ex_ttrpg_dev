defmodule ExTTRPGDev.RuleSystem.Vocabulary do
  @moduledoc """
  Single source of truth for the library's structural vocabulary — the
  reserved concept type IDs and metadata keys the library itself defines to
  interpret rule-system config.

  The *semantics* of every name are documented in the moduledoc of the
  module that reads it: the "Structural Vocabulary" section of
  `ExTTRPGDev.RuleSystem.Loader`, which links to each feature's rules module
  (`ExTTRPGDev.RuleSystem.ResourceRules` for a resource's keys, say). This
  module exists so each name
  is spelled exactly once in code: renaming or extending the vocabulary must
  never require a grep-sweep across the library.

  Consumers that need a name in a pattern-match position bind it to a module
  attribute at compile time (e.g. `@progression_type Vocabulary.progression_type()`).
  """

  @award_type "award"
  @progression_type "character_progression"
  @roll_type "roll"
  @rolling_method_type "rolling_method"
  @class_level_field "level"
  @multiclass_key "multiclass"
  @resource_type "resource"
  @event_type "event"
  @resource_action_type "resource_action"
  @resource_max_field "max"
  @resource_used_field "used"
  @resource_current_field "current"
  @resource_temporary_field "temporary"
  @resource_unlimited_field "unlimited"
  @table_type "table"
  @time_unit_type "time_unit"
  @option_available_when_key "option_available_when"
  @option_variable "option"
  @applied_level_field "level"
  @applied_field "applied"
  @levels_key "levels"
  @ends_on_key "ends_on"
  @reduced_on_key "reduced_on"
  @lasts_key "lasts"
  @pc_available_key "pc_available"
  @requires_field_key "requires_field"
  @activation_key "activation"
  @crit_range_key "crit_range"
  @bonus_from_key "bonus_from"
  @bonus_from_source "source"
  @roll_modifiers_key "roll_modifiers"
  @all_rolls "*"
  @target_variable "target"
  @overflow_variable "overflow"
  @roll_variable "roll"
  @total_variable "total"
  @on_depleted_key "on_depleted"
  @on_replenished_key "on_replenished"
  @contribution_filter_key "filter"
  @grants_key "grants"
  @granted_field "granted"
  @progression_source_key "source"

  # All concept metadata keys read by the library at runtime, and `level`,
  # which nothing reads as metadata (a concept's level is its type's
  # level_field) but which stays reserved for the class-level and
  # applied-level nodes, so no schema can declare it; FieldRules refuses
  # it on a concept. Any other key must be a field of its type's schema,
  # or the load fails (see FieldRules.check/2). Kept as a plain list;
  # the MapSet is built at call time because embedding a compile-time
  # MapSet literal violates its opaque type under dialyzer.
  @structural_metadata_keys ~w(
    name type required_count available_when effect_target roll_reference roll
    filter choices level requires starting_equipment target_type dice dice_field bonus_field
    contributes hidden value_type multiclass
    max temporary keeps depletes_on recovers_on temporary_expires_on unlimited_when
    during spends restores applies
    entries fixed_values decisions levels ends_on reduced_on pc_available equals lasts takes
    crit_range roll_modifiers on_depleted on_replenished outcomes grants requires_field
    activation source bonus_from
  )

  @doc "Reserved type ID for award concepts (XP grants, level-ups)."
  def award_type, do: @award_type

  @doc "Reserved type ID for character advancement (progression) concepts."
  def progression_type, do: @progression_type

  @doc """
  The metadata key listing the concepts a concept grants while it is
  active (`grants = [{type = "feature", id = "rage", when = "..."}]`).
  """
  def grants_key, do: @grants_key

  @doc """
  The field name of the node the library synthesizes on each granted
  concept, at least 1 while a grant of it holds (e.g.
  `feature('rage').granted`).
  """
  def granted_field, do: @granted_field

  @doc """
  The metadata key on a selection progression naming the concept it picks
  for (`source = "class.wizard"`), recorded on the inventory items it adds.
  """
  def progression_source_key, do: @progression_source_key

  @doc "Reserved type ID for die-roll definition concepts."
  def roll_type, do: @roll_type

  @doc """
  The key on a `contributes` entry whose target is a wildcard
  (`type(*).field`) narrowing which concepts it reaches by their metadata
  (`filter = {weapon_type = "ranged"}`).
  """
  def contribution_filter_key, do: @contribution_filter_key

  @doc """
  The metadata key on a roll giving the lowest natural face of its one die
  that is a critical (`crit_range = 20`).
  """
  def crit_range_key, do: @crit_range_key

  @doc """
  The metadata key on a roll naming where its `bonus_field` is read from
  (`bonus_from = "source"`; see `ExTTRPGDev.RuleSystem.RollRules`).
  """
  def bonus_from_key, do: @bonus_from_key

  @doc """
  The `bonus_from` value reading a roll's bonus from the source of the
  character's held item of the target (a spell's class).
  """
  def bonus_from_source, do: @bonus_from_source

  @doc """
  The metadata key of the list of roll modifiers a concept declares
  (advantage, rerolls, minimum die results, a lower crit range).
  """
  def roll_modifiers_key, do: @roll_modifiers_key

  @doc "The `roll` value of a roll modifier that affects every roll the system defines."
  def all_rolls, do: @all_rolls

  @doc """
  The name a roll modifier's `target_when` formula uses for the concept
  being rolled for, in reference position: `skill(target).proficiency`.
  """
  def target_variable, do: @target_variable

  @doc """
  The bare name a resource hook's `when` formula reads the left-over
  amount of the spend that triggered it by: `overflow >= 10`.
  """
  def overflow_variable, do: @overflow_variable

  @doc """
  The bare name a rolled outcome action's outcome `when` formulas read
  the natural roll by: `roll == 20`.
  """
  def roll_variable, do: @roll_variable

  @doc """
  The bare name a rolled outcome action's outcome `when` formulas read
  the roll's total by, with its modifier and the made roll's bonus:
  `total >= 10`.
  """
  def total_variable, do: @total_variable

  @doc """
  The resource hook keys, by the change that runs them: `:depleted` when
  a resource's current value drops to 0, `:replenished` when it rises
  from 0.
  """
  def hook_keys, do: %{depleted: @on_depleted_key, replenished: @on_replenished_key}

  @doc "Reserved type ID for rolling-method concepts."
  def rolling_method_type, do: @rolling_method_type

  @doc """
  The field name of the level node the library synthesizes on each concept
  of a system's `class_concept_type` (e.g. `class('fighter').level`).
  """
  def class_level_field, do: @class_level_field

  @doc """
  The metadata key of the table on a class concept that governs taking the
  class as a character's second or later class.
  """
  def multiclass_key, do: @multiclass_key

  @doc "Reserved type ID for resource concepts (hit points, spell slots, limited-use features)."
  def resource_type, do: @resource_type

  @doc "Reserved type ID for recovery event concepts (short rest, long rest, dawn)."
  def event_type, do: @event_type

  @doc "Reserved type ID for resource action concepts (exchanges such as spending a Hit Die)."
  def resource_action_type, do: @resource_action_type

  @doc "Reserved type ID for random table concepts (personality traits, trinkets, madness)."
  def table_type, do: @table_type

  @doc "Reserved type ID for time unit concepts (second, round, minute, hour)."
  def time_unit_type, do: @time_unit_type

  @doc """
  The concept type IDs the library reserves for its own meaning. None of
  them can be a system's `appliable_concept_types`.
  """
  def reserved_concept_types do
    [
      @award_type,
      @progression_type,
      @roll_type,
      @rolling_method_type,
      @resource_type,
      @event_type,
      @resource_action_type,
      @table_type,
      @time_unit_type
    ]
  end

  @doc """
  The key of a choice definition's per-option gate: a formula evaluated once
  for each option, with the option bound to `option_variable/0`.
  """
  def option_available_when_key, do: @option_available_when_key

  @doc """
  The name an `option_available_when` formula uses for the option it is
  evaluated for, in reference position: `skill(option).proficiency`.
  """
  def option_variable, do: @option_variable

  @doc """
  The field names of the nodes the library synthesizes on each resource
  concept, as `%{max: ..., used: ..., current: ..., temporary: ...,
  unlimited: ...}` (e.g. `resource('hit_points').current`).
  """
  def resource_fields do
    %{
      max: @resource_max_field,
      used: @resource_used_field,
      current: @resource_current_field,
      temporary: @resource_temporary_field,
      unlimited: @resource_unlimited_field
    }
  end

  @doc """
  The field names of the nodes the library synthesizes on each concept of
  an appliable concept type, as `%{level: ..., applied: ...}` (e.g.
  `condition('exhaustion').level`, `condition('poisoned').applied`).
  """
  def applied_fields, do: %{level: @applied_level_field, applied: @applied_field}

  @doc """
  The metadata key on an appliable concept giving how many levels it has
  (exhaustion's 6). A concept without it is applied or not.
  """
  def levels_key, do: @levels_key

  @doc """
  The metadata key on an appliable concept listing the events that end it
  (e.g. `ends_on = ["long_rest"]`).
  """
  def ends_on_key, do: @ends_on_key

  @doc """
  The metadata key on a leveled appliable concept listing the events that
  lower its level (e.g. exhaustion's `reduced_on`).
  """
  def reduced_on_key, do: @reduced_on_key

  @doc """
  The metadata key on an appliable concept giving how long it lasts in
  time (`lasts = {amount = 1, unit = "minute"}`).
  """
  def lasts_key, do: @lasts_key

  @doc """
  The metadata keys read only on concepts of an appliable type (`levels`,
  `ends_on`, `reduced_on`, `lasts`). The loader warns when one turns up
  elsewhere.
  """
  def appliable_metadata_keys, do: [@levels_key, @ends_on_key, @reduced_on_key, @lasts_key]

  @doc """
  The metadata key that, set to `false` on a concept, keeps it out of the
  options player-character building offers. Creatures may still select it.
  """
  def pc_available_key, do: @pc_available_key

  @doc """
  The metadata key naming the boolean item field that must be true, on an
  inventory item of a concept, for the concept's contributions and roll
  modifiers to apply (`requires_field = "attuned"`).
  """
  def requires_field_key, do: @requires_field_key

  @doc """
  The metadata key, on a concept of an inventory type, holding what a
  character must meet to set each of the type's boolean item fields true
  (`[equipment.naveket.activation.attuned]`; see
  `ExTTRPGDev.RuleSystem.ActivationRules`).
  """
  def activation_key, do: @activation_key

  @doc """
  The structural metadata keys that mean something only on a concept of
  one reserved type, by type ID. The loader warns when one turns up on a
  concept of another type.
  """
  def type_scoped_metadata_keys do
    %{
      @resource_type =>
        ~w(max temporary keeps depletes_on recovers_on temporary_expires_on unlimited_when
           on_depleted on_replenished),
      @resource_action_type => ~w(during spends restores applies outcomes),
      @event_type => ~w(takes),
      @roll_type => [@crit_range_key, @bonus_from_key],
      @table_type => ~w(entries),
      @time_unit_type => ~w(equals),
      @progression_type => [@progression_source_key]
    }
  end

  @doc "The set of concept metadata keys the library reads at runtime."
  def structural_metadata_keys, do: MapSet.new(@structural_metadata_keys)

  @doc """
  The decision scope tuple for a choice made under a progression.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.Vocabulary.progression_scope("asi_or_feat")
      {"character_progression", "asi_or_feat"}

  """
  def progression_scope(progression_id), do: {@progression_type, progression_id}

  @doc """
  The canonical choice ID for the nth (1-based) choice of a progression.

  ## Examples

      iex> ExTTRPGDev.RuleSystem.Vocabulary.progression_choice_id(2)
      "choice_2"

  """
  def progression_choice_id(n) when is_integer(n) and n >= 1, do: "choice_#{n}"
end
