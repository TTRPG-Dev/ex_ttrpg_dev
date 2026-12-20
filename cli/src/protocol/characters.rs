//! Responses about characters: the sheet, saved characters, links,
//! instances and spells.

use serde::Deserialize;

use super::{AppliedEntry, PendingChoice, ResourceEntry, TableResult};

#[derive(Deserialize)]
pub(crate) struct CopiedCharacter {
    pub(crate) copied: String,
    pub(crate) created: String,
    pub(crate) name: String,
}

#[derive(Deserialize)]
pub(crate) struct DeletedCharacter {
    pub(crate) deleted: String,
}

#[derive(Deserialize)]
pub(crate) struct CharactersList {
    pub(crate) characters: Vec<CharacterSummary>,
}

#[derive(Deserialize)]
pub(crate) struct CharacterSummary {
    pub(crate) slug: String,
    pub(crate) name: String,
    pub(crate) rule_system: String,
}

#[derive(Deserialize)]
pub(crate) struct CharacterData {
    pub(crate) temp_id: Option<String>,
    pub(crate) slug: Option<String>,
    pub(crate) name: String,
    pub(crate) rule_system: String,
    /// The concept the character was instantiated from (a creature), with
    /// its descriptive metadata; `None` for a character built the usual way.
    #[serde(default)]
    pub(crate) instance: Option<InstanceSection>,
    /// The characters this one holds, by label (a Wild Shape form).
    #[serde(default)]
    pub(crate) linked_characters: Vec<LinkedCharacterEntry>,
    /// Set when this sheet is a linked character's: whose, and under what label.
    #[serde(default)]
    pub(crate) linked_from: Option<LinkedFrom>,
    #[serde(default)]
    pub(crate) class_levels: Vec<ClassLevelEntry>,
    #[serde(default)]
    pub(crate) choices: Vec<ChoiceEntry>,
    #[serde(default)]
    pub(crate) character_lists: Vec<CharacterListCategory>,
    #[serde(default)]
    pub(crate) concept_types: Vec<ConceptTypeValues>,
    #[serde(default)]
    pub(crate) selected_concepts: Vec<SelectedConcept>,
    /// The resources the character has. Absent from an engine older than #359.
    #[serde(default)]
    pub(crate) resources: Vec<ResourceEntry>,
    /// The concepts applied to the character (conditions). Absent from an
    /// engine older than #359.
    #[serde(default)]
    pub(crate) applied: Vec<AppliedEntry>,
    #[serde(default)]
    pub(crate) pending_choices: Vec<PendingChoice>,
    #[serde(default)]
    pub(crate) awarded_xp: Option<i64>,
    /// Set by `resolve_choice` when it answered a table choice.
    #[serde(default)]
    pub(crate) table_result: Option<TableResult>,
}

#[derive(Deserialize)]
pub(crate) struct LinkedCharacterEntry {
    pub(crate) label: String,
    pub(crate) name: String,
    /// The name of the concept it was instantiated from, if it was.
    pub(crate) instance_of: Option<String>,
}

#[derive(Deserialize)]
pub(crate) struct LinkedFrom {
    pub(crate) character: String,
    pub(crate) name: String,
    pub(crate) label: String,
}

/// What `characters.link` and `characters.unlink` report.
#[derive(Deserialize)]
pub(crate) struct LinkResult {
    pub(crate) character: String,
    pub(crate) label: String,
    pub(crate) name: String,
}

/// What an instantiated character is: its concept, and that concept's
/// descriptive metadata as details (`Size: Medium`) and sections of named
/// entries (traits, actions).
#[derive(Deserialize)]
pub(crate) struct InstanceSection {
    pub(crate) concept_type_name: String,
    pub(crate) name: String,
    #[serde(default)]
    pub(crate) details: Vec<InstanceDetail>,
    #[serde(default)]
    pub(crate) sections: Vec<InstanceEntries>,
}

#[derive(Deserialize)]
pub(crate) struct InstanceDetail {
    pub(crate) label: String,
    pub(crate) value: String,
}

#[derive(Deserialize)]
pub(crate) struct InstanceEntries {
    pub(crate) label: String,
    pub(crate) items: Vec<NamedEntry>,
}

#[derive(Deserialize)]
pub(crate) struct NamedEntry {
    pub(crate) name: String,
    pub(crate) description: String,
}

/// One class a character has levels in; the engine lists the first class first.
#[derive(Deserialize)]
pub(crate) struct ClassLevelEntry {
    #[allow(dead_code)]
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) level: i64,
}

#[derive(Deserialize)]
pub(crate) struct SelectedConcept {
    pub(crate) progression: String,
    #[allow(dead_code)]
    pub(crate) id: String,
    pub(crate) label: String,
}

#[derive(Deserialize)]
pub(crate) struct ChoiceEntry {
    pub(crate) type_name: String,
    pub(crate) value: String,
    /// The concept is attributed to the character but not applied (a
    /// drow's race): it's who the character is, without its mechanics.
    #[serde(default)]
    pub(crate) attributed: bool,
}

#[derive(Deserialize)]
pub(crate) struct CharacterListCategory {
    pub(crate) label: String,
    pub(crate) items: Vec<String>,
}

#[derive(Deserialize)]
pub(crate) struct ConceptTypeValues {
    pub(crate) name: String,
    pub(crate) concepts: Vec<ConceptValues>,
}

#[derive(Deserialize)]
pub(crate) struct ConceptValues {
    pub(crate) name: String,
    pub(crate) fields: Vec<FieldValue>,
}

#[derive(Deserialize)]
pub(crate) struct FieldValue {
    pub(crate) name: String,
    pub(crate) value: String,
}

#[derive(Deserialize)]
pub(crate) struct SaveResult {
    pub(crate) slug: String,
}

/// `characters.spells`: one entry per class the character prepares
/// through (a multiclassed caster has one per spellcasting class), and
/// one per other source it holds spells from (a high elf's cantrip).
#[derive(Deserialize)]
pub(crate) struct PreparationStateResponse {
    #[serde(default)]
    pub(crate) classes: Vec<ClassPreparation>,
    #[serde(default)]
    pub(crate) other_sources: Vec<OtherSpellSource>,
}

/// Spells held from a source that isn't a preparing class, such as a race.
#[derive(Deserialize)]
pub(crate) struct OtherSpellSource {
    #[serde(rename = "type")]
    pub(crate) source_type: String,
    pub(crate) name: String,
    #[serde(default)]
    pub(crate) items: Vec<String>,
    pub(crate) spell_save_dc: Option<i64>,
    pub(crate) spell_attack_bonus: Option<i64>,
}

/// One class's preparation: its own mode, cap, pool and prepared spells.
#[derive(Deserialize)]
pub(crate) struct ClassPreparation {
    pub(crate) class: String,
    pub(crate) name: String,
    pub(crate) preparation_mode: Option<String>,
    pub(crate) cap: Option<i64>,
    #[serde(default)]
    pub(crate) eligible_items: Vec<String>,
    #[serde(default)]
    pub(crate) prepared_items: Vec<String>,
    #[serde(default)]
    pub(crate) always_active: Vec<String>,
    pub(crate) spell_save_dc: Option<i64>,
    pub(crate) spell_attack_bonus: Option<i64>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deserializes_linked_characters_and_linked_from() {
        let c: CharacterData = serde_json::from_value(serde_json::json!({
            "name": "Wolf",
            "rule_system": "dnd_5e_srd",
            "linked_characters": [{"label": "familiar", "name": "Biscuit", "instance_of": "Mastiff"}],
            "linked_from": {"character": "elora", "name": "Elora", "label": "wild_shape"}
        }))
        .unwrap();
        assert_eq!(
            c.linked_characters[0].instance_of.as_deref(),
            Some("Mastiff")
        );
        assert_eq!(c.linked_from.unwrap().label, "wild_shape");
    }

    #[test]
    fn deserializes_an_instance_section_and_defaults_it_to_none() {
        let with: CharacterData = serde_json::from_value(serde_json::json!({
            "name": "Wolf",
            "rule_system": "dnd_5e_srd",
            "instance": {
                "concept_type": "creature",
                "concept_type_name": "Creature",
                "id": "wolf",
                "name": "Wolf",
                "details": [{"label": "Size", "value": "Medium"}],
                "sections": [{"label": "Actions", "items": [{"name": "Bite", "description": "+4 to hit"}]}]
            }
        }))
        .unwrap();
        let instance = with.instance.unwrap();
        assert_eq!(instance.details[0].value, "Medium");
        assert_eq!(instance.sections[0].items[0].name, "Bite");

        let without: CharacterData = serde_json::from_value(
            serde_json::json!({"name": "Thorin", "rule_system": "dnd_5e_srd"}),
        )
        .unwrap();
        assert!(without.instance.is_none());
    }

    #[test]
    fn deserialize_copied_character() {
        let json = r#"{"copied":"aria","created":"aria_copy_1","name":"Aria (copy)"}"#;
        let c: CopiedCharacter = serde_json::from_str(json).unwrap();
        assert_eq!(
            (&*c.copied, &*c.created, &*c.name),
            ("aria", "aria_copy_1", "Aria (copy)")
        );
    }

    #[test]
    fn deserialize_character_data_minimal() {
        let json = r#"{
            "name": "Aria",
            "rule_system": "dnd_5e_srd",
            "choices": [],
            "character_lists": [],
            "concept_types": []
        }"#;
        let c: CharacterData = serde_json::from_str(json).unwrap();
        assert_eq!(c.name, "Aria");
        assert_eq!(c.rule_system, "dnd_5e_srd");
        assert!(c.slug.is_none());
        assert!(c.temp_id.is_none());
        assert!(c.pending_choices.is_empty());
    }

    #[test]
    fn deserialize_character_data_with_optionals() {
        let json = r#"{
            "temp_id": "abc123",
            "slug": "aria-1",
            "name": "Aria",
            "rule_system": "dnd_5e_srd",
            "choices": [{"type_name":"Race","value":"Elf"}],
            "character_lists": [{"label":"Skill Proficiencies","items":["Stealth"]},{"label":"Languages","items":["Common"]}],
            "concept_types": [],
            "pending_choices": [{"type":"pending","id":"hp_1","name":"Level 1 HP","count":1,"roll":"d8","options":[{"id":"fire_bolt","label":"Fire Bolt: Level 0, evocation (VS)"}]}]
        }"#;
        let c: CharacterData = serde_json::from_str(json).unwrap();
        assert_eq!(c.slug.as_deref(), Some("aria-1"));
        assert_eq!(c.choices[0].type_name, "Race");
        assert!(!c.choices[0].attributed);
        assert_eq!(c.character_lists[0].label, "Skill Proficiencies");
        assert_eq!(c.character_lists[0].items, vec!["Stealth"]);
        let pending = &c.pending_choices;
        assert_eq!(pending[0].id, "hp_1");
        assert_eq!(pending[0].roll.as_deref(), Some("d8"));
        assert_eq!(pending[0].count, Some(1));
    }

    #[test]
    fn deserialize_attributed_choice() {
        let json = r#"{"type_name":"Race","value":"Elf","attributed":true}"#;
        let choice: ChoiceEntry = serde_json::from_str(json).unwrap();
        assert!(choice.attributed);
    }

    #[test]
    fn deserialize_selected_concept() {
        let json = r#"{"progression":"Spells Known","id":"fire_bolt","label":"Fire Bolt: Level 0, evocation (VS)"}"#;
        let s: SelectedConcept = serde_json::from_str(json).unwrap();
        assert_eq!(s.progression, "Spells Known");
        assert_eq!(s.id, "fire_bolt");
        assert_eq!(s.label, "Fire Bolt: Level 0, evocation (VS)");
    }

    #[test]
    fn deserialize_preparation_state_per_class() {
        let json = r#"{"classes": [
            {
                "class": "cleric",
                "name": "Cleric",
                "preparation_mode": "prepared",
                "cap": 5,
                "eligible_items": ["bless","cure_wounds","guiding_bolt"],
                "prepared_items": ["bless","cure_wounds"],
                "always_active": ["sacred_flame"]
            },
            {"class": "bard", "name": "Bard", "preparation_mode": "all"}
        ]}"#;
        let r: PreparationStateResponse = serde_json::from_str(json).unwrap();
        let [cleric, bard] = r.classes.as_slice() else {
            panic!("expected two classes")
        };
        assert_eq!(cleric.class, "cleric");
        assert_eq!(cleric.preparation_mode.as_deref(), Some("prepared"));
        assert_eq!(cleric.prepared_items, vec!["bless", "cure_wounds"]);
        assert_eq!(cleric.always_active, vec!["sacred_flame"]);
        assert_eq!(bard.name, "Bard");
        assert!(bard.cap.is_none());
        assert!(bard.eligible_items.is_empty());
    }

    #[test]
    fn deserialize_preparation_state_other_sources() {
        let json = r#"{"classes": [], "other_sources": [
            {"type": "race", "id": "high_elf", "name": "High Elf", "items": ["light"],
             "spell_save_dc": 13, "spell_attack_bonus": 5}
        ]}"#;
        let r: PreparationStateResponse = serde_json::from_str(json).unwrap();
        let [high_elf] = r.other_sources.as_slice() else {
            panic!("expected one other source")
        };
        assert_eq!(high_elf.source_type, "race");
        assert_eq!(high_elf.items, vec!["light"]);
        assert_eq!(high_elf.spell_save_dc, Some(13));
    }

    #[test]
    fn deserialize_preparation_state_no_class() {
        let r: PreparationStateResponse = serde_json::from_str(r#"{"classes": []}"#).unwrap();
        assert!(r.classes.is_empty());
    }
}
