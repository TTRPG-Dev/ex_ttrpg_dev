//! Table play: a character's resources and resource actions.

use serde::Deserialize;

/// One resource the character has: hit points, Hit Dice, a feature's uses.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct ResourceEntry {
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) current: i64,
    pub(crate) max: i64,
    /// The temporary pool (temporary hit points); `None` for a resource
    /// without one.
    pub(crate) temporary: Option<i64>,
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
}

/// `characters.resources`'s reply.
#[derive(Deserialize)]
pub(crate) struct ResourcesResponse {
    pub(crate) resources: Vec<ResourceEntry>,
    pub(crate) actions: Vec<ActionEntry>,
}
