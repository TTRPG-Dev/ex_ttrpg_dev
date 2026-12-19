# Changelog

All notable changes to `ex_ttrpg_dev` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Tracking starts at 0.15.0; earlier releases are not covered here.
## [0.17.0] - 2026-12-19

### Added

- Track equipped body armor, heavy armor and shields

- Encode barbarian class-table features

- Encode bard class-table features

- Encode cleric class-table features

- Encode druid Wild Shape limits

- Encode fighter and Champion class-table features

- Encode monk class-table features

- Encode paladin class-table features

- Encode ranger class-table features

- Encode rogue Sneak Attack dice

- Encode sorcerer and Draconic Bloodline features

- Encode warlock class-table features

- Encode wizard Arcane Recovery

- Encode Keen Senses, Menacing and Dwarven Toughness

- Encode Half-Elf ability increases and Skill Versatility

- Encode Dragonborn Draconic Ancestry and Breath Weapon

- Remove spells not defined in SRD 5.0

- Add a Dice value type

- Add dice(count, sides) and dice arithmetic

- Let accumulators hold dice

- Let mapping steps produce dice

- Roll dice-valued nodes via a roll definition's dice_field

- Warn on roll definitions without exactly one dice source

- Report a concept roll's results grouped by die size

- Add an opt-in class_concept_type module key

- Record which class gained each level

- Add a level node to every class concept

- Split the total level among a character's classes

- Level up into a named class, with multiclass prerequisites

- Activate multiclassed classes, with first-class-only effects

- Grant a multiclassed class's reduced proficiency lists

- Surface a multiclassed class's sub-choices as pending

- Roll a multiclassed level with its own class's hit die

- Validate multiclass tables when a system loads

- Warn about multiclass tables outside the class concept type

- Enable class levels

- Key class features off the class's own level

- Grant starting proficiencies and hit points from the first class only

- Multiclass prerequisites and proficiencies for every class

- Multiclass spell slots and per-class spellcasting

- Synthesize max, used and current nodes for resources

- Validate recovery events and resource actions at load

- Store resource usage and report resources

- Spend, restore and set temporary resource amounts

- Trigger recovery events

- Perform resource actions

- Let a decision carry free text

- Add a random table concept type

- Validate choices answered from a table

- Roll on and list random tables

- Answer a character's table choices

- Roll table choices when generating and auto-resolving

- Encode the Acolyte's suggested characteristics

- Describe pending table choices with their table's rows

- Validate fixed_values and decisions on instantiable concepts

- Instantiate a character from a concept's fixed values

- Let a character hold linked characters

- Sample SRD creatures and challenge ratings

- Bind a concept variable in a formula

- Gate a choice's options with option_available_when

- Give each skill a proficiency node

- Say whether a character has a concept

- Declare appliable_concept_types in module.toml

- Synthesize level and applied nodes on appliable concepts

- Store applied concepts on Character

- Apply and remove concepts on a character

- Let a resource action apply a concept

- Delete the answers under a removed applied concept

- Gain or lose levels of an applied concept

- List an applied concept's unanswered choices as pending

- Pc_available = false keeps a concept out of root options

- Leave pc_available = false out of sub-choice options

- Leave pc_available = false out of progression options

- Choose an alignment at character creation

- Give every race its SRD size

- A decision records whether its concept applies

- An unapplied root decision activates no concepts

- Attributed_concepts/2 lists concepts held as identity only

- A concept attributed but not applied grants no equipment

- An instantiable concept's decisions take `apply`

- Drow and kobold creatures, each with its race

- Validate ends_on and reduced_on on appliable concepts

- Applied entries record a duration per application

- Resource_action applies can give its own ends_on

- Trigger_event counts down durations and reduced_on

- Time_unit reserved concept type

- Validate lasts on appliable concepts and takes on events

- Durations record time left, and apply_concept takes :lasts

- Resource_action applies can give its own lasts

- Pass_time/4 counts down time-limited durations

- An event's takes passes time in trigger_event

- Declare second, round, minute, hour and day

- Crit_range on roll definitions

- Load and validate roll_modifiers (#213)

- Make rolls with their roll modifiers (#213)

- Roll modifiers for SRD races, classes and armor (#213)

- Bare variables a caller supplies (#243)

- Spend past 0 with overflow: :clamp (#243)

- Resource hooks on depleting and replenishing (#243)

- Rolled outcome actions (#243)

- The SRD's 14 conditions and exhaustion (#226)

- Hit points, rests and turn events (#278)

- Exhaustion halves hit points and eases on a long rest (#278)

- Hit Dice, one pool per die size (#278)

- Regain Hit Dice on a long rest, the player picking which (#278)

- Fall unconscious or die on dropping to 0 hit points (#243)

- Death saving throws (#243)

- A rolled action may make one of the system's rolls

- Roll modifiers that add or take away dice (#300)

- The blessed condition (#300)

- Resources an event empties (#298)

- Resources whose current value survives a moved max (#297)

- Concept changes record what they do to kept resources (#297)

- Hit points keep their current value; exhaustion 4 halves them (#297)

- If(condition, then, else) (#217)

- Wildcard contribution targets with a filter (#219)

- Roll typed dice entries from a concept's metadata (#219)

- Roll!/5 with critical: true doubles the dice (#219)

- Weapon damage rolls (#219)

- Fighter Fighting Style with Archery (#219)

- Validate concept grants and give granted concepts a node (#210)

- Make granted concepts active while their grants hold (#210)

- Delete answers under grants that stop holding (#210)

- Let a boolean item field declare max_active (#218)

- Add items and set their fields within activation caps (#218)

- Apply an item's effects only while a required field is true (#218)

- Add a non-raising resolved_state/2 (#334)

- Answer a choice on a made character in the library (#335)

- List root concepts' unanswered choices as pending (#337)

- Load activation prerequisites on inventory concepts (#285)

- Refuse activating an item whose requirement isn't met (#285)

- Apply an activation's on_refused consequence (#285)


### Changed

- Bump system version to 1.1.0

- Bump system version to 2.0.0

- Bump to 2.1.0 for multiclassing

- Bump to 2.2.0 for the Acolyte's characteristics

- Expose how often progressions select a concept

- Build a character from its decoded JSON map

- List sub-choice options in one module

- Bump to 2.4.0 for skill proficiency

- Bump to 2.5.0 for alignment and race size

- Bump to 2.6.0 for the drow and kobold creatures

- Warn about every appliable-only key, not just levels

- Advance durations by a step function

- Bump to 2.7.0 for time units

- Make rolls by roll id, not by target concept type

- Expose Evaluator.evaluate_condition/3

- Bump to 2.8.0 for roll modifiers

- Move resource usage steps to ResourceUsage

- Share the resource gate evaluation

- Compute speed from a base so conditions can halve or zero it

- Bump to 2.9.0 for conditions

- Bump to 2.10.0 for rests, hit points and Hit Dice

- Bump to 2.11.0 for dropping to 0 and death saves

- Make a roll from already-resolved nodes

- Bump to 2.12.0 for the blessed condition

- Bump to 2.12.1 for the Hit Dice budget fix

- Bump to 2.13.0 for kept hit points and exhaustion 4 halving

- Write class gates with if (#217)

- Bump to 2.13.1 for the if-gated class formulas

- Weapon attack_bonus as an accumulator (#219)

- Bump to 2.14.0 for weapon damage rolls and Archery

- List a concept's selected concepts in one helper

- Evaluate a character without raising, under resolved_state/2

- Tell the sheet's held answers from one evaluation (#210)

- Share the non-raising evaluation behind evaluation_failed (#218)

- Rename the raising evaluator resolved_state!/2 (#334)

- Carry resolve_all's loop state in one map (#334)

- Describe a change to a character with a Change struct (#335)

- Pass the cap check's arguments plainly (#335)

- Finish every change in one shared step (#335)

- List every route a concept can be selected by (#336)

- Read selections from Selections (#336)

- Read requires_field selections from Selections (#336)

- Read choices from Selections (#336)

- Reach concepts through Selections.choice_targets/2 (#336)

- Answer sub-choices through Resolution (#337)

- Read root concepts from Selections (#337)

- Leave root concepts' choices to the library (#337)

- Count a sub-choice's answers left in one function (#345)

- Build ResourceRules' check context in one function (#285)


### Documentation

- Amount formulas must resolve to whole numbers

- Describe random tables and free-text answers

- Note that perform/4 spends when its concept is already applied

- Table entries ignore pc_available

- Tell storage adapters to persist the whole character map

- Regain Hit Dice after the long rest, not before

- Stabilize by spending the death save successes left

- The order the Hit Dice budget still needs (#298)

- Active_effects/2 holds kept usage as stored (#297)

- Document concept grants and mark audit gap G1 fixed (#210)

- Document activation caps and requires_field (#218)

- Point evaluation at resolved_state/2; say which bang functions raise (#334)

- Document wildcard targets in WildcardContributions (#338)

- Document rolls and roll modifiers in RollRules (#338)

- Document resources, hooks and rolled actions in their modules (#338)

- Say every change records a kept resource's clamp (#338)

- Document grants in GrantRules (#338)

- Document applied concepts in AppliedRules (#338)

- Document time units in TimeRules (#338)

- Document random tables in TableRules (#338)

- Document instantiable concepts in InstanceRules (#338)

- Document concept files' nodes and contributions (#338)

- Say a node is a table with a type or a formula (#338)

- Document pc_available in PcAvailability (#338)

- Document requires_field once, in InventoryRules (#338)

- Point CLAUDE.md's choice-gate and class-level sections at Loader (#338)

- Repoint cross-references at the modules sections moved to (#338)

- Fix the references mix docs reported as broken (#338)

- Document the required load validation order (#339)


### Fixed

- Ship LICENSE as a regular file, not a symlink

- Apply proficiency bonus for Acolyte skill proficiencies

- Add DAG edges for effect `when` conditions

- Accept numeric choice `contributes_value`

- Reject non-number/non-string choice `contributes_value`

- Use numeric `contributes_value` for Half-Elf ASI

- Reject a non-numeric mapping input

- Accept any numeric roll bonus again

- Error on a condition that is neither boolean nor number

- Name dice(count, sides) on a wrong-arity dice call

- Pool dice of different sizes

- Limit pending sub-choice options to the choice's list

- Don't count a class at levels before it was taken

- Support class levels in systems whose levels start at 0

- Reject a class_concept_type that isn't chosen at creation

- Reject non-table choices instead of crashing the load

- Don't stack barbarian and monk Unarmored Defense

- Don't stack Draconic Resilience with Unarmored Defense

- Hide the character-wide spell DC and attack bonus

- Don't fail a character's evaluation over a bad resource max

- Reject contributions to a resource's synthesized nodes

- Reject contributes on resources, events and resource actions

- Say which events a resource action is allowed during

- Warn about resource keys on other concept types

- Reject malformed resource usage in saved characters

- Warn about unrounded division in resource amounts

- Answer a table choice once per selection of its concept

- Leave a table choice pending when random resolution can't answer it

- Stop collecting active concepts at one already collected

- Reject a table that grants the concept rolling on it

- List concepts a table granted on the character sheet

- Only link characters of the owner's rule system

- Warn, don't fail, on decisions without fixed_values

- Refuse linked characters under non-string labels

- Leave sibling selections out of pending sub-choices

- Don't offer skills a character is already proficient in

- Follow sub-choice option rules in random generation

- Refuse a table answer for a concept the character lacks

- Read a reserved type's own keys as metadata, never nodes

- Drop answers under concepts the character doesn't have

- Refuse selecting an appliable concept except by applying

- Fail the load when pc_available leaves nothing to offer

- Preparation and roll references skip unapplied root decisions

- Keep unknown top-level and metadata fields on save

- Keep unknown fields on a character's nested entries

- Carry slot unknown fields through recomputation

- Keep unknown fields on resource usage entries

- Trigger_event survives a concept listed twice

- Track visited time units in a list, not a MapSet

- Validate time units before what reads them

- Handle a concept listed twice once per walk

- Compare durations in base units before skipping one

- Refuse item.<field> in roll modifier gates that can't have it

- Don't halve hit points at exhaustion 4 until #297

- Make the death save a saving throw (#243)

- Check a made roll's fields when the system loads

- Aura of Protection only while the paladin is conscious

- A long rest's Hit Dice budget doesn't carry over (#298)

- An event's resource hooks run for its net change (#298)

- A hook's apply or remove runs no kept-resource hooks (#297)

- Instant death needs damage remaining (#297)

- Parse node and contribution formulas at load (#293)

- A contribution's when = false fails the load (#293)

- Item.<field> parses only where it's substituted (#293)

- Roll a whole number in a dice_field's metadata as flat damage (#219)

- Answers under a picked concept aren't gated or pruned by its grant (#210)

- Reading a character's concepts doesn't raise when it can't evaluate (#210)

- Random characters answer granted concepts' choices (#210)

- Keep visited granted concepts in a map, for dialyzer

- Record kept-resource clamps when items change (#218)

- Return an error when a cap can't be checked (#218)

- Refuse a kept-resource clamp that can't evaluate instead of raising (#218)

- Return evaluation_failed from table-time changes instead of raising (#218)

- Record kept-resource clamps when preparing or auto-adding items (#218)

- Read an item's missing fields as its schema's defaults (#218)

- Refuse at load the items that would start over a cap (#218)

- Spec in_effect?/2's system as a map (#218)

- Let a change repair a character that can't be evaluated (#218)

- Refuse at load selecting a requires_field concept outside the inventory (#218)

- Return pending slot evaluation failures as errors (#334)

- Return class_levels/2 evaluation failures as errors (#334)

- Return multiclass check evaluation failures as errors (#334)

- Return progression choice evaluation failures as errors (#334)

- Return evaluation failures as errors (#334)

- Return resources/2 as {:ok, resources} or an error (#334)

- Return valid_sub_choices/4 as {:ok, options} or an error (#334)

- Return random resolution as {:ok, ...} or an error (#334)

- Record kept-resource clamps for every change (#333)

- Refuse answering a sub-choice that has all its answers (#335)

- Add the item a randomly answered inventory choice grants (#337)

- List a picked class's choices once, not also as a multiclass (#345)

- Fail the load for a roll without a usable target_type (#347)

- Validate rolls before the resource actions that make them (#347)

- Check activate/4's requirements against what it prepares (#285)

## [0.16.0] - 2026-11-26

### Added

- Parse an optional library_requirement from module.toml

- Add Versioning helpers for canonical rule system content

- Mark dnd_5e_srd as canonical content for lib 0.15.x

- Record the rule system's content version on generated characters

- Query which saved characters depend on a rule system version

- Let host applications report rule system dependents

- Decide whether a canonical rule system release may be applied

- Write a rule system Source back to a TOML directory

- Define the RuleSystem.Store behaviour for rule system content

- Add a filesystem Store adapter under local_system_configs

- Seed and sync bundled systems into the rule system store

- Load a rule system at a character's recorded version

- List installed rule systems with their stored metadata

- Clone a rule system under a new slug

- Update a modifiable rule system, refusing non-modifiable ones

- Log no-op rule system sync decisions at debug level

- Make the character store adapter configurable (#164)

- Make the rule system store adapter configurable (#165)

- Accept slugs in any script, NFC-normalised and length-capped

- Characters_depending_on/1 finds a system's characters at any version

- RuleSystems.delete_system/1 removes a modifiable rule system (#95)

- RuleSystems.create_system/1 scaffolds an empty local system (#94)

- Clone_system/3 takes an optional :name for the clone

- RuleSystems.fetch_module/2 reads a system's metadata without loading it

- RuleSystems.add_concept_type/2 declares a concept type (#98)


### Changed

- Return plain :ok from validate_choice_options/1

- Extract RuleModule.from_map/1's validation and parsing

- Use reduce_while consistently in InventoryRules parsing

- Have InventoryItem.set_field/4 reuse fetch_schema_field/2

- Derive current level from the level node's own mapping steps

- Give RuleModule a t() type

- Split Loader into reading a Source and building from it

- Load and list rule systems through the store

- Extract installed-entry resolution from load_system

- Clarify the filesystem store's nested-version listing

- Encode the store's .store.toml sidecar with TomlElixir

- Rename Characters.Store to Characters.Store.FileSystem

- Define the Characters.Store behaviour over its adapters

- Move the store slug rule into a shared Slug module

- Take the match rule as a predicate when finding dependents

- Separate collecting results from choosing what to ask

- Share the store write of create_system and clone_system

- Let Editing's field validation serve more than [module]

- Let a library edit of a system refuse from inside the edit


### Documentation

- Add library-specific README for ex_ttrpg_dev

- Add CHANGELOG for ex_ttrpg_dev

- Fix Graph.build moduledoc to match its returned cycle error

- Document Characters.concept_options/4

- Document the unified rule system store, sync, and cloning

- Spell out what Store.put/3's :already_exists must cover (#193)

- Stop saying character_file_path!/1 never raises

- Note that characters saved under old-style slugs are no longer listed

- Note that rule systems with slugs over 200 bytes are no longer listed


### Fixed

- Include LICENSE in ex_ttrpg_dev Hex package

- Render README and CHANGELOG as hexdocs pages

- Don't crash on an explicit "options" => nil choice def

- Avoid O(n^2) effects accumulation while loading concept files

- Give Character.t() real field types

- Skip nested versions whose module.toml disagrees with their directory

- Fail listing the store when a slug directory can't be read

- Reject slugs that could escape the characters directory (#184)

- Make slugify/1 produce only valid slugs (#184)

- Save character files atomically (#183)

- Keep non-ASCII letters and digits in derived system slugs (#94)

- Refuse over-long system slugs with their own error (#94)

- Tell an occupied slug apart from a taken one (#193)

- Don't report :slug_taken when the occupied-slug recheck can't list (#193)

- Don't list a decomposed character file its slug can't load

- Strip a character file's .json extension only once

- Keep non-ASCII rule systems listed on macOS HFS+

- Don't delete another writer's temp file on a name clash

- Report where a character went when an overwrite can't restore it

- Don't fail an overwrite whose old file is already gone

- Hold clone_system's new slug to the form create_system requires

- Clone_system/3 refuses a non-string slug instead of raising

- Refuse a concept that isn't a table instead of crashing the load


## [Unreleased]

### Documentation

- Add library-specific README for ex_ttrpg_dev
- Add CHANGELOG for ex_ttrpg_dev

### Fixed

- Include LICENSE in ex_ttrpg_dev Hex package
- Render README and CHANGELOG as hexdocs pages

Prior releases (up through 0.15.0) aren't itemized here; see the
[GitHub releases page](https://github.com/TTRPG-Dev/ex_ttrpg_dev/releases)
and `git log` for that history.
