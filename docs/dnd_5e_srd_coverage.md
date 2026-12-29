# D&D 5e SRD Coverage Audit

This document tracks how much of the D&D 5e System Reference Document is
encoded in the bundled `dnd_5e_srd` rule system
(`apps/ex_ttrpg_dev/priv/system_configs/dnd_5e_srd/`), and — where something
is *not* encoded — whether that is because the content simply hasn't been
written yet, or because `ex_ttrpg_dev` can't express it today.

The second category is the important one: each library gap (`G1`, `G2`, …) is
written so it can be lifted into a GitHub issue.

## Source

The audit was done against a plain-text extraction of **SRD 5.0** (the text's
own page footers read "System Reference Document 5.0"). Line ranges below refer
to that file (`dnd_5e_srd.txt`, 66,952 lines). The extraction comes from a PDF,
so tables are flattened column-by-column and OCR substitutes `I`/`l` and `1`/`l`
freely (`ld6` for `1d6`); every number encoded from it should be checked
against the prose, not just the flattened table.

### Spells not in SRD 5.0 were removed

The system used to ship 326 spells; the SRD 5.0 text defines 304. The other
22 (Animal Friendship, Arcane Gate, Beast Sense, Blade Ward, Branding Smite,
Compulsion, Counterspell, Druidcraft, Eldritch Blast, Feign Death, Find
Familiar, Fire Bolt, Friends, Goodberry, Guardian of Faith, Hellish Rebuke,
Hunter's Mark, Poison Spray, Power Word Heal, Spare the Dying, Tsunami,
Vicious Mockery) came from SRD 5.1 or the Player's Handbook and were removed
in system version 2.0.0. The bundled system ships SRD 5.0 Open Game Content
only.

Several SRD 5.0 features *name* spells the document never defines: Guardian
of Faith in the Life Domain and Oath of Devotion spell lists, *hellish
rebuke* in Tiefling Infernal Legacy, *eldritch blast* in warlock invocation
prerequisites, *find familiar* in Pact of the Chain. Those references are
omitted from the encoding rather than filled in from another source.

## Status legend

| Status | Meaning |
| --- | --- |
| **Encoded** | Present and mechanically wired. |
| **Partial** | Some of it is encoded; the rest is listed. |
| **Encodable** | Not encoded yet, but the library can express it today. Content work only. |
| **Gap** | Needs library work first. Linked to a `G` entry below. |
| **Reference** | Descriptive content with no character mechanics (lore, GM procedure). Could be stored as metadata-only concepts; low priority. |

## Coverage by section

| SRD section | Lines | Status | Notes |
| --- | --- | --- | --- |
| Legal / OGL | 1–244 | n/a | |
| Races (9 races, 7 subraces) | 245–1055 | Partial | Ability increases, speed, darkvision, languages, weapon/tool proficiencies, resistances encoded. See [Races](#races). |
| Classes (12 classes, 1 subclass each) | 1056–12649 | Partial | Hit points, proficiencies, saves, skills, starting equipment, ASI slots, spellcasting encoded. Class *features* largely absent. See [Classes](#classes). |
| Multiclassing | 12650–13615 | Encoded | Class levels, prerequisites, reduced proficiencies and choices, hit dice per class, multiclass spell slots, per-class DC/attack, Unarmored Defense not stacking. Per-class spell lists G14 (#222). |
| Alignment | 13616–13727 | Encoded | `alignment` concept type and a required building choice; unaligned is kept from player characters (`pc_available = false`). Nothing in the SRD keys mechanics off it for PCs. |
| Languages | 13728–13921 | Encoded | |
| Inspiration | 13922–13975 | Gap | G7 (play state: a boolean the GM awards and the player spends). |
| Backgrounds (Acolyte only) | 13976–14236 | Partial | Skills (with proficiency bonus), languages, equipment, and the personality trait / ideal / bond / flaw tables (roll, pick, or write your own) encoded. Starting gold (15 gp) is not: there's no currency-holdings model. |
| Equipment: wealth, armor, weapons, gear, tools | 14237–17540 | Partial | All armor, weapons, tools encoded. The SRD 5.0 text has no starting-wealth-by-class table (it only mentions the optional rule to spend coin on gear). Weapon attack and damage rolls encoded (#219): `weapon_damage` (typed `damages`) and `versatile_damage` (two-handed), with `attack_bonus` / `damage_bonus` accumulators. Encumbrance is Encodable (weights exist; needs a carried-weight accumulator). |
| Mounts, vehicles, trade goods | 17541–17965 | Partial | Trade goods encoded. Mounts / tack / vehicles are Encodable as equipment. Mount stat blocks are Encodable as creatures (riding horse encoded). |
| Expenses, lifestyle, food, services | 17966–18440 | Encodable | Equipment-like price lists. |
| Feats (Grappler only) | 18441–18492 | Encoded | Prerequisite (Str 13) encoded. Its advantage against a creature you're grappling is Encodable as a situational roll modifier (#213), but a feat taken through a progression isn't an active concept, so its roll modifiers (like its `contributes`) wouldn't apply; the pin is procedure. |
| Using Ability Scores | 18493–19682 | Encoded | Modifiers, proficiency bonus, checks, saves, passive checks, carrying capacity formula is Encodable. Advantage/disadvantage, rerolls, minimum die and crit range are roll modifiers (G5, #213). |
| Adventuring: time, movement, environment | 19683–20210 | Partial / Reference | Units of time (second, round, minute, hour, day) encoded as `time_unit` concepts (#260). Travel pace, falling, suffocation, vision — procedure. Exhaustion-producing hazards are G7. |
| Resting | 20211–20278 | Encoded | #278: `short_rest` (1 hour) and `long_rest` (8 hours, needs 1 hit point) events; a `hit_points` resource with temporary hit points, all restored on a long rest; one Hit Dice pool per die size (a multiclass character has several), spent during a short rest for the die + Con modifier. A long rest refills a hidden budget of half the character's level (minimum 1), and the caller spends it on `regain_hit_die_dN` actions for the sizes the player picks, after triggering the rest: the budget isn't emptied between rests, so regaining first gives back too many (#298). The rests' "at least" length, an interrupted rest and one long rest per 24 hours are the caller's. Song of Rest's bonus die is still G7. |
| Between adventures (downtime) | 20279–20470 | Reference | |
| Combat | 20471–21881 | Partial / Gap | Initiative and AC encoded. Attack and damage rolls encoded (#219), a critical hit doubling the damage dice when the caller passes `critical: true`; damage's floor of 0 is the caller's; dropping to 0 encoded (#243): unconscious, instant death from left-over damage, death saves as a rolled action making the saving throw roll for a hidden `death` saving throw (so saving throw bonuses and roll modifiers apply), with success and failure tallies, `stable` and `dead` conditions, all cleared or reset by healing; damage taken at 0 hit points, when to roll and a stable creature's 1d4-hour recovery are the caller's; conditions encoded (#226, see the appendix row); a natural 20 is a critical hit on `weapon_attack` (`crit_range`, #213); cover and two-weapon fighting are the caller's. |
| Spellcasting rules | 21882–22487 | Encoded | Slots (as resources regained on a long rest, warlock Pact Magic slots on any rest, #279), known/prepared, save DC, attack bonus, multiclass slot table, per-class DC and attack bonus. Per-class spell lists and per-source ability for non-class sources G14. |
| Spell lists | 22488–24131 | Encoded | `classes` on each spell. |
| Spell descriptions (304) | 24132–35812 | Partial | All 304, and only these, are encoded. Name, level, school, casting time, range, components, duration, concentration, ritual, classes encoded. Description text, material component text, "at higher levels" scaling, damage/save info are Encodable as metadata. Cantrip damage scaling is Encodable as a mapping node. Spell effects on the target are mostly not encoded; Bless's is, as the `blessed` condition (#300): a d4 added to attack rolls and saving throws (death saves included) for 1 minute, applied by the caller, who also ends it early when concentration ends. |
| Appendix: Conditions (14 + exhaustion) | 35813–36062 | Encoded | `condition` concepts with their SRD text (#226), appliable (#216); exhaustion has 6 levels. Encoded effects on the character's own rolls are roll modifiers (#213): attack disadvantage (blinded, poisoned, prone, restrained, exhaustion 3), attack advantage (invisible), ability check disadvantage (poisoned, exhaustion 1), save disadvantage (restrained on Dexterity, exhaustion 3), frightened's as situational. Speed 0 (grappled, restrained, exhaustion 5) and halved (exhaustion 2) through hidden counters on `condition_limits`. Petrified resists every damage type. Each long rest reduces exhaustion by 1 (#278; the SRD's food-and-drink proviso is the caller's). Exhaustion 4's halved hit point maximum is counted but not applied: halving the resource's max would take the same amount off a hurt character's current hit points (#297). Description only: rolls made against the creature, automatic failures (not a roll modifier kind), what a creature can't do, and one condition including another (paralyzed is incapacitated). |
| Appendix: Pantheons | 36063–37114 | Reference | |
| Appendix: Planes of existence | 37115–37399 | Reference | |
| Traps | 37400–38021 | Reference | |
| Diseases | 38022–38189 | Reference / Gap | Effects on a character (e.g. sewer plague exhaustion) are G7. |
| Madness | 38190–38557 | Reference / Gap | Random tables Encodable, though their ranged entries must be repeated (G13); applied effects G7. |
| Objects | 38558–38723 | Reference | Object AC/HP tables. |
| Poisons | 38724–39040 | Encodable / Gap | Purchasable as equipment (Encodable); effects G7. |
| Magic items A–Z (~240) | 39041–46959 | Encodable / Gap | Name, type, rarity, attunement Encodable as equipment metadata. Flat bonuses (`+1` armor, Ring/Cloak of Protection) Encodable via `when = "item.equipped"`. "Set a score to N" items (Gauntlets of Ogre Power, Belt of Giant Strength, Amulet of Health) Encodable via an intermediate node: `total_score = max(score_before_items, set_score)`, with items contributing N to `set_score`. Contributing `max(0, N - total_score)` to `total_score` directly would be a cycle. Exact for one set-score item per ability; two would sum, which needs a max-combining accumulator. Attunement: `requires_field = "attuned"` and a `max_active` cap (G9, #218). Charges are G7. |
| Sentient items, artifacts | 46960–47362 | Reference | |
| Monsters (rules + ~210 stat blocks) | 47363–61763 | Partial | Drow and kobold encoded as creatures; the rest Encodable as creatures (G11, fixed). A humanoid's race is attributed without applying its mechanics (`apply = false`, drow) or is a creature-only race (`pc_available = false`, kobold). The challenge rating table (XP, proficiency bonus) is encoded. Legendary actions, lair actions, innate spellcasting are Encodable as metadata text. |
| Appendix: Misc. creatures (~97) | 61764–65798 | Partial | Mastiff, riding horse, wolf, brown bear and mammoth encoded as creatures; the rest Encodable the same way. |
| Appendix: NPCs (21) | 65799–66952 | Encodable | As creatures (G11, fixed). |

## Races

| Trait | Status |
| --- | --- |
| Ability score increases, speed, darkvision, languages | Encoded |
| Dwarf: poison resistance, combat training, tool choice | Encoded |
| Hill Dwarf: Dwarven Toughness (+1 HP per level) | Encoded |
| Elf: Keen Senses (Perception proficiency) | Encoded |
| High Elf: wizard cantrip (Intelligence-based) | Partial — the choice is Encodable; casting it with Int while a class casts with another ability is G14 |
| Half-Elf: +1 to two other abilities, two skills (Skill Versatility) | Encoded as choices. "Two *different* abilities" is not enforced — G3 |
| Half-Orc: Menacing (Intimidation proficiency) | Encoded |
| Half-Orc: Relentless Endurance, Savage Attacks | G7; Savage Attacks needs extra dice on a critical only (a roll modifier gated on `critical: true`), open |
| Dragonborn: Draconic Ancestry (damage type, resistance, breath weapon DC and dice) | Encoded (`draconic_ancestry` concept type) |
| Tiefling: Infernal Legacy (thaumaturgy; *hellish rebuke* at 3rd, *darkness* at 5th) | Encodable (level-gated grants, #210), G14 |
| Fey Ancestry, Brave, Gnome Cunning, Dwarven Resilience (advantage) | Encoded as situational roll modifiers (#213): reported with the roll, not applied |
| Lucky (reroll 1s) | Encoded as a `reroll_below` roll modifier (#213) |
| Stonecunning / Artificer's Lore (conditional double proficiency) | Situational double proficiency isn't a roll modifier kind; open |
| Size | Encoded as `size` metadata (no mechanics; not yet shown on the sheet) |
| Age, alignment tendencies | Encodable as metadata (no mechanics) |

## Classes

Every class-table column that is a number derived from level is now encoded
as a `mapping` or `formula` node on the class concept. Class concepts are
only displayed while active, so these appear only for characters of that class.
All of them key off the class's own level (`class('fighter').level`), so a
multiclassed character gets each class's features at its own level. Proficiency
bonus and XP stay on the total level.

| Class | Encoded | Still open |
| --- | --- | --- |
| Barbarian | Rages per day (and unlimited at 20th), rage damage, Brutal Critical dice, Unarmored Defense (Con, shield allowed), Fast Movement (+10 ft unless in heavy armor), Primal Champion | Rage encoded (#279): a `rages` resource (long rest) and a `rage` action applying `raging` for 1 minute, with advantage on Strength saves and Athletics checks outside heavy armor; its resistance is described only (metadata can't be gated on armor), Rage Damage is #314; rages are unlimited at 20th (`unlimited_when`, #362); Relentless Rage is an unlimited resource from 11th level whose uses since the last rest set its DC (10 + 5 per use, #362), the caller spending one when the save is made; Reckless Attack / Danger Sense encoded as situational roll modifiers (#213); Berserker features (G7) |
| Bard | Bardic Inspiration die and uses (Cha mod, min 1) as a resource (long rest, and short rest from 5th for Font of Inspiration, #279), Superior Inspiration regaining one use on a caller-triggered Roll Initiative event with none left (#363), Song of Rest die | Jack of All Trades (Encodable — see note); Expertise limited to proficient skills (G3); Magical Secrets cross-list choice (G3); level-gated feature list (Encodable, grants #210) |
| Cleric | Channel Divinity uses as a resource (short or long rest), one pool with the paladin's as multiclassing says (#279), Destroy Undead CR, Divine Intervention as a rolled d100 action at or under the cleric level (always at 20th), a failure locked until a long rest (#363) | Divine Intervention's 7-day lockout after a success is a resource nothing recovers: the caller restores it (recovering over time is deferred); Life Domain always-prepared spells exist already; Disciple of Life healing bonus needs spell healing rolls, open |
| Druid | Wild Shape max CR, swim/fly unlock, Wild Shape uses as a resource (short or long rest, #279), unlimited at 20th for Archdruid (#362) | Wild Shape replaces stats with a beast's: the form can be held as a linked character (G11, fixed); switching to it while active is G12 |
| Fighter | Action Surge and Second Wind as resources (short or long rest), with a `second_wind` action that heals 1d10 + fighter level (#279), Indomitable as a resource (long rest, #363), Extra Attack count, Champion crit range (a `crit_range` roll modifier, #213) | Remarkable Athlete (Encodable — see note); Fighting Style choice encoded (#219): Archery (+2 to ranged weapon attacks, a wildcard contribution); Great Weapon Fighting Encodable (`reroll_below` on two-handed / versatile melee damage rolls); Defense needs whether armor is worn; Dueling how many weapons are wielded; Protection and Two-Weapon Fighting are procedure. Paladin and ranger styles at 2nd level are Encodable (a granted feature with the style choice, #210) |
| Monk | Martial Arts die, Ki points as a resource (short or long rest, #279), Perfect Self regaining 4 on Roll Initiative with none left, Wholeness of Body (Open Hand) as a resource with an action healing 3 x monk level (#363), Ki save DC, Unarmored Defense (Wis, no shield), Unarmored Movement | Martial Arts using Dex for monk weapons (Encodable now that weapon bonuses are accumulators, #219, but a contribution of the difference would need a max-combining accumulator) |
| Paladin | Lay on Hands pool and Divine Sense uses as resources (long rest), Channel Divinity shared with the cleric's (#279), Cleansing Touch (Cha mod, min 1) and Holy Nimbus (Devotion) as resources (long rest, #363), Aura of Protection (+Cha to all saves), aura range | Divine Smite (extra radiant dice on a hit, the caller's to roll; open); Channel Divinity Oaths (G7) |
| Ranger | Favored Enemy / Natural Explorer counts | Favored enemy creature-type choice (Encodable as concept type), Hunter's choices at 3/7/11/15 (Encodable, granted features with choices, #210) |
| Rogue | Sneak Attack dice, Reliable Talent (a `minimum_die` roll modifier, #213), Stroke of Luck as a resource (short or long rest, #363) | Expertise (G3), Evasion / Uncanny Dodge (G7) |
| Sorcerer | Sorcery points as a resource (long rest, and 4 on a short rest at 20th for Sorcerous Restoration, #279), Metamagic known count, Draconic Resilience (+1 HP/level, AC 13 + Dex unarmored), Flexible Casting both ways (#279): created 1st- to 5th-level slots go in the slot level's temporary pool and vanish on a long rest, and any slot, Pact Magic ones included, converts to its level in points | Metamagic options as a progression (Encodable), Dragon Ancestor choice (Encodable, can reuse `draconic_ancestry`), Elemental Affinity (spell damage rolls, open) |
| Warlock | Invocations known count, Mystic Arcanum levels, Pact Magic slots as a resource (short or long rest) and Eldritch Master regaining them once per long rest (#279), Dark One's Own Luck (short or long rest) and Hurl Through Hell (long rest) as Fiend resources (#363) | Invocation prerequisites by pact / spell (G3), Pact Boon choice (Encodable) |
| Wizard | Arcane Recovery (#279): a daily use that, during a short rest, opens a budget of half the wizard level in slot levels, spent by one action per 1st- to 5th-level slot regained | Spell Mastery / Signature Spells (G7) |

**Note — skill proficiency restructure (done, 2.4.0).** Each skill has a
`proficiency` accumulator counting the sources that make the character
proficient (class, race and background choices, fixed grants, creature stat
blocks), and `modifier = ability mod + PB × min(1, proficiency)`, so
proficiency from two sources adds the bonus once. Jack of All Trades and
Remarkable Athlete can now read whether a skill is proficient: half
proficiency contributes `floor(PB / 2) × (1 - min(1, proficiency))`.
Expertise still needs an `expertise` node and its choice (G3).

## Library bugs found while encoding

These are defects in existing behaviour, not missing features. Each should be
filed as a bug.

### B1. Effect `when` formulas don't add DAG edges — fixed (#208)

`Graph.add_effect_edges/3` added edges for the node references in an effect's
`value`, but not for those in its `when`. An effect gated on another node
(`when = "character_trait('armor_worn').body == 0"`) could therefore be
evaluated before that node was resolved. It worked only because every
`when` in the bundled system is `item.equipped`, which references no nodes.

`when` references now add edges like `value` references do. This system
still writes gating into `value` formulas (`x * (1 - min(1, worn))`) from
before the fix; moving those to `when` is a content cleanup, not a
correctness need.

### B2. Numeric `contributes_value` crashes the loader — fixed (#209)

The Loader documented a choice's `contributes_value` as *any* value, but an
integer (`contributes_value = 1`) reached `Expression.extract_refs/1`, which
only accepts strings, and the system failed to load with a
`FunctionClauseError`. This system worked around it with
`contributes_value = "1"`.

Numbers are now contributed as constants and strings as formulas; any other
type fails `Graph.build/1` with `:invalid_contributes_value`. The Half-Elf
choices are back to `contributes_value = 1`.

## Library gaps

Each entry is written to be filed as an issue.

### G1. Level-gated grants — fixed (#210)

**Problem.** Most class and subclass features, and some racial traits
(Tiefling's Infernal Legacy), are granted automatically when the character
reaches a level. The library has no "grant this concept / effect when
expression X becomes true" mechanism. Effects support `when`, so *numeric*
effects can be gated, but concepts (a feature with a name and description
that should appear on the sheet) cannot.

**Wanted.** A way for a concept to declare child grants with a condition, e.g.
`grants = [{type = "class_feature", id = "rage", when = "class_level('barbarian') >= 1"}]`,
with granted concepts becoming active (and displayed) only while the condition
holds.

**Unblocks.** Every class's feature list; subclass features; Infernal Legacy.

**Now.** A concept's `grants` list concepts it makes active while it is
active and each grant's `when` holds; grants nest, a granted concept's
choices become pending once granted, and their answers are deleted if the
grant stops holding. Each granted concept gets a `granted` node, so
formulas can read it. The SRD's feature lists aren't encoded with it yet.

### G2. Per-class levels (multiclassing) — fixed (#211)

**Problem.** The system has one `character_level`. Multiclassing needs a level
per class: hit dice, class features, and class-table columns key off class
level; proficiency bonus and XP key off total level; multiclass spell slots
use a weighted sum (full + ½ half + ⅓ third casters); only a subset of
proficiencies is granted when taking a second class; prerequisites (13 in the
primary ability of both classes) gate the choice.

**Wanted.** A notion of class levels (a level-up decision records *which*
class gained the level) and an expression to reference them, with total level
derived from their sum.

**Now.** `class_concept_type` in `module.toml` gives every class a
`class('x').level` node. `Characters.level_up/3` records which class gained a
level, and levels without a record go to the first class. A
`[class.x.multiclass]` table declares the prerequisite, the reduced
proficiency lists and the choices of a non-first class, and
`first_class_only` contributes cover saving throws and first-level hit
points. Content encodes the weighted spell slot sum (third casters aren't
in the SRD). Spell lists per class remain G14 (#222). Remaining limit:
#240 (hit die rolls assume one decision per level). #239 (a multiclass
choice could repeat another class's pick) is fixed by G3's option filter.

### G3. Choice constraints that depend on character state — option filter fixed (#239)

**Problem.** Choices take a static `options` list or a level/class filter.
Several SRD choices are constrained by what the character already has:
Expertise (only skills you're proficient in), Half-Elf ability increases
(two *different* abilities), Magical Secrets (any class's list), warlock
invocations (prerequisites such as "Pact of the Blade feature" or "*eldritch
blast* cantrip").

**Wanted.** Choice options filtered by an expression over the candidate and
the character (e.g. `option_when = "skill(option).proficiency >= 1"`), plus
a "distinct from sibling choice" constraint, plus prerequisites on concepts
that reference other active concepts rather than only numeric nodes.

**Now (option filter).** A choice may declare `option_available_when`, a
formula evaluated per option with the option bound to `option`. Every skill
choice declares `"skill(option).proficiency == 0"`, so no skill choice offers
a skill the character already holds, from any class, race or background.
Same-type choices of one concept already exclude each other's selections.
Still open: Expertise (an `expertise` node and a choice gated on
`skill(option).proficiency >= 1`), Magical Secrets, and invocation
prerequisites that name other concepts (Expertise is #263). Random character
generation (`Characters.random_character!/1`) applies the filter too, picking
every root before any sub-choice so a background's skills are known first
(#264).

The filter only prevents a duplicate when the choice comes after the source.
SRD 5.0 (Backgrounds, Proficiencies, line 14013) says a character who "would
gain the same proficiency from two different sources" may choose a different
one of the same kind instead. That isn't encoded: a cleric who picks Insight
and then takes Acolyte holds Insight twice, and the bonus is added once, so
the class pick is wasted; two fixed grants of one skill aren't caught at all;
and the rule's replacement may be any skill, not only one from the choice's
list. Tracked in #262 (a duplicated proficiency grants a replacement choice).

### G4. Spell replacement on level-up

Already tracked as **#92**.

### G5. Roll modifiers: advantage, rerolls, minimums, crit range — fixed (#213)

**Problem.** A `roll` concept is `dice + bonus_field`. A large share of the
SRD's character mechanics are roll modifiers rather than bonuses: advantage /
disadvantage (Fey Ancestry, Brave, Danger Sense, Reckless Attack, heavy armor
stealth disadvantage), rerolling (Halfling Lucky, Great Weapon Fighting),
minimum results (Reliable Talent), expanded crit range (Champion), and
conditional bonuses (Stonecunning applies only to stonework).

**Now.** A concept declares `roll_modifiers` naming the roll(s) they affect
and a kind (`advantage`, `disadvantage`, `reroll_below`, `minimum_die`,
`crit_range`), narrowed by `target`, `when` and `target_when`. A roll has a
`crit_range` for the modifiers to lower. `Characters.roll!/4` applies them,
and reports those with a `situation` ("against being frightened") instead of
applying them. Encoded: Lucky, Brave, Dwarven Resilience, Fey Ancestry, Gnome
Cunning, Danger Sense, Reckless Attack, Reliable Talent, Champion's Improved
and Superior Critical, and armor's Stealth disadvantage while worn. Great
Weapon Fighting is Encodable now that weapons have damage rolls (#219). Stonecunning's
conditional double proficiency isn't a roll modifier kind.

### G6. Dice-valued nodes — fixed (#214)

**Problem.** Nodes evaluated to numbers or booleans. Martial Arts die, Bardic
Inspiration die, Sneak Attack dice, Brutal Critical, breath weapon damage are
all dice, and could only be encoded as two numbers (count and size) and
re-assembled by the reader.

**Now.** `ExTTRPGDev.RuleSystem.Dice` is a node value: formulas build it with
`dice(count, sides)` and combine it with `+`/`-` (integers, or dice of any
size, pooled as e.g. `2d6+1d8`) and `*` (positive integers); mapping steps
may output dice notation
(`[[1, "1d4"], [5, "1d6"]]`); accumulators accept dice bases; and a roll
definition rolls a dice-valued field with `dice_field`. Dice show as notation
(`2d6+3`) on the sheet and in JSON. This system's content still encodes these
features numerically; moving it onto dice values is content work.

### G7. Play state and resources — resources fixed (#215), applied concepts fixed (#216), durations fixed (#259, #260)

**Problem.** A character is a build (decisions, inventory, rolled values,
effects). The SRD's table-time state has nowhere to live: current and
temporary hit points, hit dice spent, death saves, expended spell slots,
limited-use features (Rage, Ki, Action Surge, Channel Divinity, item
charges) with short/long-rest recovery, conditions applied to the character,
exhaustion level, inspiration, and toggled states (raging, wild-shaped).

**Wanted.** A resource model: a node declares a maximum, the character
stores current usage, and named recovery events (short rest, long rest, dawn)
reset it. Conditions and toggles as character-applied concepts whose effects
are active while applied.

**Note.** This may belong in a host application rather than the library; the
issue should decide that boundary explicitly.

**Now (resources).** Concepts of the reserved `resource` type declare a `max`
and optionally `temporary = true` (temporary hit points); the character stores
only usage, and formulas read `resource('id').current` / `.max`. `event`
concepts (short rest, long rest, dawn) are triggered by the caller and recover
resources through their `recovers_on` (fully, or by a formula amount), gated by
an optional `requires`. `resource_action` concepts are the choices made during
a rest: spend a fixed amount of one resource to restore a (possibly rolled)
amount of another, e.g. a Hit Die for hit points. Direct spend / restore covers
everything else (damage, potions). Timekeeping (rest length, one long rest per
24 hours) is the host's. This system's content declares hit points and Hit
Dice (#278) and the class features #279 lists (Rage, Ki, Action Surge and
others), spell slots and Pact Magic slots, Arcane Recovery and Flexible
Casting (#279). An action's `restores` can add to a temporary pool instead
(`temporary = true`), stacking past the max, as a created spell slot does.
The rest of the SRD's features with uses between rests are resources too
(#363). A subclass feature's max reads an accumulator only the subclass
contributes to, since a subclass's own nodes evaluate whether or not it was
picked. A caller-triggered Roll Initiative event recovers Superior
Inspiration and Perfect Self. A resource can be unlimited while a formula
holds (`unlimited_when`, #362), still counting its uses: rages and Wild
Shape at 20th level, and Relentless Rage, whose DC reads the count. Gap:
Divine Intervention's 7-day lockout needs recovery over time, so the
caller restores it. Still open: death saves, conditions, exhaustion,
inspiration, toggled states, and event-scoped bonuses to actions (Song of
Rest's extra die when Hit Dice are spent during a short rest).

**Now (applied concepts, #216).** A system lists `appliable_concept_types` in
`module.toml` (e.g. `condition`), and `Characters.apply_concept/5` /
`remove_concept/4` put a concept of one on a character or take it off. While
applied it is active, so its `contributes`, metadata (Rage's
`damage_resistances`) and decided choices apply. A concept may declare
`levels = N` (exhaustion 1–6) and is applied at one of them. Formulas read
the state through loader-synthesized nodes, `condition('exhaustion').level`
and `condition('poisoned').applied`, which are inputs, so `when` conditions
read them without cycles. A `resource_action` may `applies` a concept, so
Rage spends a use and applies raging in one step. There are no separate
toggles: every SRD toggle is an applied concept without levels, and
Inspiration fits a resource (max 1). Durations counted in events end
applied concepts automatically (#259: `ends_on`, `reduced_on`, an
override per application, each application with its own duration as the
SRD's conditions have), and so do durations in time (#260: `time_unit`
concepts, `lasts`, `pass_time/4`, and `takes` on an event). Still open:
death saves and dropping to 0 (#243), concentration (one state replacing
another), resources recovering over time, and the conditions themselves
as content (#226).

### G8. Conditional expressions — fixed (#217)

**Problem.** The expression grammar had comparisons and boolean logic but no
way to turn a boolean into a number, and no `if`. Gated values were written as
arithmetic tricks: `x * (1 - min(1, armor_worn))`, `max(0, 19 - strength)`.

**Now.** `if(condition, then, else)`: the condition must be a boolean (no
0/1 coercion), only the branch taken is evaluated, and references in all
three arguments are dependencies. Unarmored Defense, Draconic Resilience,
Fast Movement, Unarmored Movement, ki and sorcery points, Aura of
Protection and the half casters' Spellcasting gate use it (2.13.1).

### G9. Inventory-wide state in formulas and caps on activation — caps fixed (#218)

**Problem.** Formulas can't ask "is any body armor equipped?", "how many
items are attuned?", or "total carried weight". The workaround is to have each
item contribute to a counter accumulator — this works (it's what the armor
counter in this system does), but caps cannot be enforced: attunement is
limited to three items, and activation caps only exist for preparation-managed
spell inventories.

**Fixed.** A boolean item field may declare `max_active` (a formula), held
when a field is set or an item added; a concept's `requires_field = "attuned"`
applies its contributions and roll modifiers only while the item has that
field true.

**Still wanted.** Inventory-wide state in formulas (counts without a counter
accumulator, item-quantity awareness for weight).

### G10. Attack and damage rolls — fixed (#219)

**Problem.** `weapon_attack` rolls a d20 + `attack_bonus`, and that bonus is a
per-weapon formula, so nothing can contribute to it (Archery fighting style,
`+1` weapons, magic item bonuses). There is no damage roll: a roll
definition's dice are fixed, but damage dice live in each weapon's metadata,
and the damage modifier depends on finesse/ranged/versatile/two-handed and
class features (Rage, Dueling, Divine Smite, Sneak Attack).

**Wanted.** Roll definitions that read dice from the target concept
(`dice_field = "damages"`), and weapon `attack_bonus` / `damage_bonus` as
accumulators so features and items can contribute.

**Now.** A roll's `dice_field` that names no node reads the concept's
metadata: dice notation, or typed entries (`[{dice = "1d8", type =
"slashing"}]`) rolled as one part each, reported in the result's `parts`.
`roll!/5` takes `critical: true` to roll the dice (and dice modifiers)
twice over. A contribution may target `type(*).field`, narrowed by a
metadata `filter`, reaching every concept with that field. Weapons'
`attack_bonus` and new `damage_bonus` are accumulators; the
`weapon_damage` and `versatile_damage` rolls use them; the fighter's
Fighting Style is a choice, with Archery encoded. Still open: Dueling,
Rage damage, Sneak Attack and Divine Smite as contributions or extra dice
gated on how the weapon is used, Savage Attacks / Brutal Critical (extra
dice on a critical only), and damage's floor of 0.

### G11. Creatures and stat blocks — fixed (#220)

**Problem.** About 330 stat blocks (monsters, misc. creatures, NPCs) can't be
represented as anything but text. Characters also *use* them: Wild Shape,
Find Familiar, conjuration spells, mounts.

**Wanted.** A decision on whether creatures are (a) characters with fixed,
non-generated values in the same system, (b) a separate entity kind in the
library, or (c) out of scope for the library. Wild Shape needs at minimum a
way to reference a creature's stats from a character.

**Fixed.** Option (a). A concept with `fixed_values` (every generated node,
keyed by node reference) and optional root `decisions` is instantiable:
`Characters.instantiate/3` builds a `Character` from it without rolling. Its
own `contributes` and those of its decisions apply, so hit points, speed,
natural armor and skill proficiencies are contributions, and a
`challenge_rating` concept the creature selects carries its XP and
proficiency bonus. Size, type, alignment, traits and actions are metadata.
`Character.linked_characters` holds other characters embedded in the owner
(a Wild Shape form, a familiar, a mount), saved and loaded with it. Applying
a form's stats while it is active is G12 (#216). A stat block's race is a
decision too: with `apply = false` (#255) it's attributed without applying,
since the stat block already includes it (a drow is an elf).

### G12. State-dependent effects (stances, forms) — stances fixed (#216)

**Problem.** Some features change what applies while active: Rage
(resistance to physical damage, bonus damage, advantage on Str checks), Wild
Shape (replace physical stats), Bladesong-style toggles. Effects can be gated
by `when`, but there is no character-owned toggle for `when` to read.

**Wanted.** Character toggles (booleans owned by the character, set by the
caller) addressable from `when` expressions. Overlaps G7.

**Now.** Stances and toggled states are applied concepts (G7, #216): active
while applied, and readable from `when` through `type('id').applied`.
Switching the active sheet to a Wild Shape form (a linked character, G11) is
still open.

### G13. Random tables and free-text character fields — fixed (#221)

**Problem.** Backgrounds carry d6/d8 personality trait, ideal, bond and flaw
tables; madness and trinket tables are random tables. There was no
random-table concept and no free-text field on a character.

**Now.** `table` is a reserved concept type with `dice` and `entries` (text,
or `{type, id}` concept references, one entry per possible total). A choice
with `type = "table"` is answered by rolling, picking an entry, or (with
`allow_custom_text = true`) the player's own words, through
`Characters.resolve_table_choice/5`. Text is stored on the character's
`Decision` (`text`); a concept entry is selected and becomes active. Random
generation and auto-resolution roll table choices. In the CLI, the builder and
`characters resolve_choice` list a table's rows and ask to roll, pick a row,
or write your own, and text answers appear on the character sheet. A saved
character missing a required choice (an Acolyte saved before 2.2.0) gets it
offered as a pending choice. Remaining limits:

- Ranged entries (the madness tables' `01–20`) aren't supported: a table
  needs one entry per total. A d100 table with ranges has to repeat entries.
- Starting wealth by class isn't a table. It's encodable as a dice-valued node
  on the class (`dice(5, 4) * 10`, via G6), but the SRD 5.0 text has no
  starting-wealth table, so this system doesn't encode it, and nothing rolls
  it into a character's coins (there's no currency-holdings model).

### G14. Per-source spellcasting ability

**Problem.** `spellcasting_ability_modifier` is a single accumulator. A
High Elf wizard cantrip uses Intelligence, a Tiefling's Infernal Legacy uses
Charisma, and a multiclassed caster has two abilities. Save DC and attack
bonus are currently character-wide.

**Wanted.** Spellcasting ability attached to the *source* of the spell (the
class, race, or item that granted it), with DC/attack computed per source.

## Encoded on this branch (system versions 1.1.0 and 2.0.0)

- An `armor_worn` counter (body, heavy, shield) contributed by equipped
  armor, so formulas can gate on wearing armor (workaround for G9).
- Class-table columns for all twelve classes, plus the ones that change
  other stats: Barbarian and Monk Unarmored Defense, Draconic Resilience,
  Fast Movement, Unarmored Movement, Primal Champion, Aura of Protection.
- Racial traits: Keen Senses, Menacing, Dwarven Toughness, Half-Elf ability
  and skill choices, Dragonborn Draconic Ancestry and Breath Weapon.
- Removed the 22 spells not defined in SRD 5.0 (2.0.0).
- Fix: the Acolyte's Insight and Religion now get the proficiency bonus
  (they were listed on the sheet but not added to the modifier).

Everything else marked **Encodable** is unblocked content work, best split into
follow-up changes by section (magic items, spell descriptions, conditions,
mounts and services).
