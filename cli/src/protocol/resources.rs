//! Table play: a character's resources and resource actions, and what a
//! change to them did.

use serde::Deserialize;

use super::ConceptRollResult;

/// One resource the character has: hit points, Hit Dice, a feature's uses.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct ResourceEntry {
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) current: i64,
    /// `None` when the system's max isn't a whole number.
    pub(crate) max: Option<i64>,
    /// The temporary pool (temporary hit points); `None` for a resource
    /// without one.
    pub(crate) temporary: Option<i64>,
    /// No limit now (a 20th-level barbarian's rages): shown in place of
    /// the count. Absent from an older engine, so it defaults to false.
    #[serde(default)]
    pub(crate) unlimited: bool,
}

/// An event (a rest), by ID and name.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct EventRef {
    pub(crate) id: String,
    pub(crate) name: String,
}

/// One resource action, and whether the character can perform it now.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct ActionEntry {
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) available: bool,
    /// The events it may only be performed during; `None` when it isn't
    /// limited.
    pub(crate) during: Option<Vec<EventRef>>,
    /// Why the system's condition for it doesn't evaluate; it's then
    /// unavailable.
    #[serde(default)]
    pub(crate) error: Option<String>,
}

impl ActionEntry {
    /// Whether the action may be performed during `event_id`.
    pub(crate) fn during_event(&self, event_id: &str) -> bool {
        self.during
            .as_ref()
            .is_some_and(|events| events.iter().any(|e| e.id == event_id))
    }
}

/// `characters.resources`'s reply.
#[derive(Deserialize)]
pub(crate) struct ResourcesResponse {
    pub(crate) resources: Vec<ResourceEntry>,
    pub(crate) actions: Vec<ActionEntry>,
}

/// A resource whose current value, temporary pool, max or unlimited state
/// changed, or whose uses changed while it was unlimited.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct ResourceChange {
    pub(crate) name: String,
    pub(crate) current_before: Option<i64>,
    pub(crate) current: i64,
    pub(crate) temporary_before: Option<i64>,
    pub(crate) temporary: Option<i64>,
    /// `None` when the resource is new, or its max isn't a whole number.
    pub(crate) max_before: Option<i64>,
    /// `None` when the system's max isn't a whole number.
    pub(crate) max: Option<i64>,
    // The unlimited state and the uses counted (`None` unless unlimited
    // before or after). Absent from an older engine, so they default.
    #[serde(default)]
    pub(crate) unlimited_before: bool,
    #[serde(default)]
    pub(crate) unlimited: bool,
    #[serde(default)]
    pub(crate) used_before: Option<i64>,
    #[serde(default)]
    pub(crate) used: Option<i64>,
}

/// An event a duration counts down, and how many more it takes.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct CountdownEntry {
    pub(crate) name: String,
    pub(crate) remaining: i64,
}

/// Time a duration has left, in the largest whole unit.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct TimeLeftEntry {
    pub(crate) amount: i64,
    pub(crate) unit_name: String,
}

/// How long one application of an applied concept has left. With
/// neither countdowns nor time, it lasts until removed.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct DurationEntry {
    pub(crate) ends_on: Vec<CountdownEntry>,
    pub(crate) time_left: Option<TimeLeftEntry>,
}

/// A concept applied to the character (a condition), with its level
/// (`None` for a concept without levels) and each running duration.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct AppliedEntry {
    pub(crate) name: String,
    pub(crate) type_name: String,
    pub(crate) level: Option<i64>,
    pub(crate) durations: Vec<DurationEntry>,
    /// The system no longer declares it: it has no effect, and is listed
    /// so it can be removed.
    #[serde(default)]
    pub(crate) inactive: bool,
}

/// An applied concept (a condition) that was applied, removed, or whose
/// level or durations changed. Levels are `None` for a concept without
/// levels; `durations` are what it has left after the change.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct AppliedChange {
    pub(crate) name: String,
    pub(crate) applied_before: bool,
    pub(crate) applied: bool,
    pub(crate) level_before: Option<i64>,
    pub(crate) level: Option<i64>,
    #[serde(default)]
    pub(crate) durations: Vec<DurationEntry>,
}

/// What a change did to the character, hooks and all.
#[derive(Deserialize, Clone, Debug, Default, PartialEq)]
pub(crate) struct TableChanges {
    pub(crate) resources: Vec<ResourceChange>,
    pub(crate) applied: Vec<AppliedChange>,
}

/// What performing an action gave: an exchange's roll and amount
/// restored, or a rolled outcome action's roll.
#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub(crate) enum ActionResult {
    Exchange {
        rolled: Option<i64>,
        restored: Option<i64>,
    },
    Rolled {
        roll: i64,
        total: i64,
        /// The 1-based outcome matched; `None` when none did.
        outcome: Option<i64>,
        /// A made roll (a death save as a saving throw), or `None` for
        /// plain dice.
        roll_result: Option<Box<ConceptRollResult>>,
    },
}

/// The reply to every command that changes resources: what changed and
/// the character's actions as they now stand, plus what the command
/// itself gives.
#[derive(Deserialize)]
pub(crate) struct ChangeResponse {
    pub(crate) changes: TableChanges,
    pub(crate) actions: Vec<ActionEntry>,
    /// A spend's amount left over past 0 (with `--clamp`).
    #[serde(default)]
    pub(crate) overflow: Option<i64>,
    /// The event triggered.
    #[serde(default)]
    pub(crate) event: Option<EventRef>,
    /// What performing an action gave.
    #[serde(default)]
    pub(crate) result: Option<ActionResult>,
}
