//! Responses about choices: pending choices and their options, tables,
//! random resolution and building a character.

use serde::Deserialize;

use super::CharacterListCategory;

#[derive(Deserialize, Clone)]
pub(crate) struct OptionEntry {
    pub(crate) id: String,
    pub(crate) label: String,
}

#[derive(Deserialize, Clone)]
pub(crate) struct PendingChoice {
    #[serde(rename = "type")]
    pub(crate) choice_type: String,
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) count: Option<i64>,
    pub(crate) roll: Option<String>,
    pub(crate) options: Option<Vec<OptionEntry>>,
    pub(crate) earned_at_level: Option<i64>,
    pub(crate) scope_type: Option<String>,
    pub(crate) scope_id: Option<String>,
    /// Set for a character building choice the character hasn't made (one
    /// its system added after it was built). It has no scope, like a
    /// progression, but `id` is a concept type, answered with one of
    /// `options` as a building choice rather than as a progression.
    #[serde(default)]
    pub(crate) building_choice: bool,
    /// Set for a choice that rolls on a table: it's answered with a
    /// [`TableAnswer`](super::TableAnswer) instead of one of `options` (which it doesn't have).
    pub(crate) table: Option<String>,
    #[serde(default)]
    pub(crate) allow_custom_text: bool,
    pub(crate) rows: Option<Vec<TableRow>>,
}

impl PendingChoice {
    /// Whether the choice can be answered: it rolls on a table, or has
    /// options left to pick from.
    pub(crate) fn answerable(&self) -> bool {
        self.table.is_some() || self.options.as_ref().is_some_and(|o| !o.is_empty())
    }
}

/// One entry of a table, with the roll that lands on it.
#[derive(Deserialize, Clone)]
pub(crate) struct TableRow {
    pub(crate) roll: i64,
    pub(crate) label: String,
}

/// What answering a table choice gave. `roll` is `None` for the player's
/// own text.
#[derive(Deserialize)]
pub(crate) struct TableResult {
    pub(crate) roll: Option<i64>,
    pub(crate) label: String,
}

#[derive(Deserialize)]
pub(crate) struct ChoicesResponse {
    pub(crate) pending_choices: Vec<PendingChoice>,
}

#[derive(Deserialize)]
pub(crate) struct RandomResolveResult {
    pub(crate) name: String,
    pub(crate) character_lists: Vec<CharacterListCategory>,
    pub(crate) resolutions: Vec<ResolutionEntry>,
}

#[derive(Deserialize)]
pub(crate) struct ResolutionEntry {
    pub(crate) name: String,
    pub(crate) selection_id: Option<String>,
    pub(crate) selection_name: Option<String>,
    /// A table choice's text answer.
    #[serde(default)]
    pub(crate) text: Option<String>,
    pub(crate) rolled_value: Option<i64>,
    pub(crate) method: Option<String>,
    pub(crate) earned_at_level: Option<i64>,
}

#[derive(Deserialize)]
pub(crate) struct BuildStartResult {
    pub(crate) temp_id: String,
    pub(crate) building_choices: Vec<BuildingChoiceGroup>,
}

#[derive(Deserialize)]
pub(crate) struct BuildingChoiceGroup {
    pub(crate) concept_type: String,
    pub(crate) name: String,
    pub(crate) concepts: Vec<OptionEntry>,
}

#[derive(Deserialize)]
pub(crate) struct BuildSubChoiceResult {
    pub(crate) sub_choices: Vec<PendingChoice>,
    #[serde(default)]
    pub(crate) table_result: Option<TableResult>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deserialize_pending_choice_type_rename() {
        // The `type` JSON field maps to `choice_type` via serde rename
        let json = r#"{"type":"available","id":"feat_1","name":"Feat Choice"}"#;
        let p: PendingChoice = serde_json::from_str(json).unwrap();
        assert_eq!(p.choice_type, "available");
        assert_eq!(p.id, "feat_1");
        assert!(p.count.is_none());
        assert!(p.roll.is_none());
        assert!(!p.building_choice);
    }

    #[test]
    fn deserialize_pending_building_choice() {
        let json = r#"{"type":"pending","id":"alignment","building_choice":true,"name":"Alignment","count":1,"options":[{"id":"lawful_good","label":"Lawful Good"}]}"#;
        let p: PendingChoice = serde_json::from_str(json).unwrap();
        assert!(p.building_choice);
        assert!(p.scope_type.is_none() && p.scope_id.is_none());
        assert!(p.answerable());
    }
}
