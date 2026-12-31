//! Responses about rule systems: listing, showing, creating, copying and
//! deleting them, and a concept's detail.

use std::collections::BTreeMap;

use serde::Deserialize;

#[derive(Deserialize)]
pub(crate) struct SystemsList {
    pub(crate) systems: Vec<String>,
}

#[derive(Deserialize)]
pub(crate) struct SystemInfo {
    pub(crate) name: String,
    pub(crate) slug: String,
    pub(crate) version: String,
    pub(crate) publisher: Option<String>,
    pub(crate) family: Option<String>,
    pub(crate) series: Option<String>,
    pub(crate) concept_types: Option<Vec<ConceptTypeSummary>>,
}

#[derive(Deserialize)]
pub(crate) struct ConceptTypeSummary {
    pub(crate) id: String,
    pub(crate) name: String,
}

/// A concept type, with its concepts and the schema its concepts' fields
/// follow.
#[derive(Deserialize)]
pub(crate) struct ConceptsList {
    pub(crate) concept_type: String,
    pub(crate) name: String,
    /// The field holding its concepts' level, if the type names one.
    pub(crate) level_field: Option<String>,
    pub(crate) fields: BTreeMap<String, SchemaField>,
    pub(crate) concepts: Vec<ConceptSummary>,
}

/// One field of a concept type's schema. The engine leaves out every key
/// the schema doesn't set, so each is optional or defaults to empty.
#[derive(Deserialize)]
pub(crate) struct SchemaField {
    #[serde(rename = "type")]
    pub(crate) field_type: String,
    pub(crate) required: bool,
    pub(crate) label: Option<String>,
    pub(crate) min: Option<f64>,
    pub(crate) max: Option<f64>,
    #[serde(default)]
    pub(crate) values: Vec<String>,
    /// The type a `concept` field names a concept of.
    pub(crate) concept_type: Option<String>,
    /// A `list`'s element.
    pub(crate) of: Option<Box<SchemaField>>,
    /// A `table`'s keys.
    #[serde(default)]
    pub(crate) fields: BTreeMap<String, SchemaField>,
}

#[derive(Deserialize)]
pub(crate) struct ConceptSummary {
    pub(crate) id: String,
    pub(crate) name: String,
}

#[derive(Deserialize)]
pub(crate) struct CreatedSystem {
    pub(crate) created: String,
    /// The version stored, possibly the library's default; `None` if the
    /// engine couldn't read it back.
    pub(crate) version: Option<String>,
    pub(crate) path: String,
}

#[derive(Deserialize)]
pub(crate) struct CopiedSystem {
    pub(crate) copied: String,
    pub(crate) created: String,
    pub(crate) name: String,
    pub(crate) path: String,
}

#[derive(Deserialize)]
pub(crate) struct AddedConceptType {
    pub(crate) added: String,
    pub(crate) path: String,
}

#[derive(Deserialize)]
pub(crate) struct DeletedSystem {
    pub(crate) deleted: String,
    pub(crate) path: String,
}

#[derive(Deserialize)]
pub(crate) struct ConceptDetail {
    pub(crate) concept_type: String,
    pub(crate) fields: ConceptFields,
}

/// Concept metadata as rendered by `show_concept_detail` — the fields a
/// `race`/`class`/`background` concept may define in its TOML entry (see
/// `ConceptDetail`'s `fields`). Not every concept type sets every field;
/// absent ones deserialize to `None`/empty.
#[derive(Deserialize)]
pub(crate) struct ConceptFields {
    pub(crate) name: Option<String>,
    pub(crate) hit_die: Option<String>,
    #[serde(default)]
    pub(crate) armor_proficiencies: Vec<String>,
    #[serde(default)]
    pub(crate) weapon_proficiencies: Vec<String>,
    #[serde(default)]
    pub(crate) languages: Vec<String>,
    #[serde(default)]
    pub(crate) damage_resistances: Vec<String>,
    #[serde(default)]
    pub(crate) contributes: Vec<ContributeEntry>,
    #[serde(default)]
    pub(crate) choices: BTreeMap<String, RequiredChoice>,
}

#[derive(Deserialize)]
pub(crate) struct ContributeEntry {
    pub(crate) target: String,
    pub(crate) value: serde_json::Value,
    pub(crate) when: Option<String>,
}

#[derive(Deserialize)]
pub(crate) struct RequiredChoice {
    pub(crate) name: Option<String>,
    #[serde(default)]
    pub(crate) required: bool,
    #[serde(rename = "type")]
    pub(crate) choice_type: Option<String>,
    pub(crate) count: Option<u64>,
    #[serde(default)]
    pub(crate) options: Vec<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deserialize_systems_list() {
        let json = r#"{"systems":["dnd_5e_srd","pathfinder"]}"#;
        let s: SystemsList = serde_json::from_str(json).unwrap();
        assert_eq!(s.systems, vec!["dnd_5e_srd", "pathfinder"]);
    }

    #[test]
    fn deserialize_created_system() {
        let json = r#"{"created":"homebrew","version":"1.0.0","path":"/x/homebrew/module.toml"}"#;
        let c: CreatedSystem = serde_json::from_str(json).unwrap();
        assert_eq!(c.created, "homebrew");
        assert_eq!(c.version.as_deref(), Some("1.0.0"));
        assert_eq!(c.path, "/x/homebrew/module.toml");

        let json = r#"{"created":"homebrew","version":null,"path":"/x/homebrew/module.toml"}"#;
        let c: CreatedSystem = serde_json::from_str(json).unwrap();
        assert_eq!(c.version, None);
    }

    #[test]
    fn deserialize_copied_system() {
        let json = r#"{"copied":"dnd_5e_srd","created":"dnd_5e_srd_copy_1","name":"SRD (copy)","path":"/x/dnd_5e_srd_copy_1"}"#;
        let c: CopiedSystem = serde_json::from_str(json).unwrap();
        assert_eq!(
            (&*c.copied, &*c.created, &*c.name, &*c.path),
            (
                "dnd_5e_srd",
                "dnd_5e_srd_copy_1",
                "SRD (copy)",
                "/x/dnd_5e_srd_copy_1"
            )
        );
    }

    #[test]
    fn deserialize_added_concept_type() {
        let json = r#"{"added":"feat","system":"homebrew","path":"/x/homebrew/module.toml"}"#;
        let a: AddedConceptType = serde_json::from_str(json).unwrap();
        assert_eq!((&*a.added, &*a.path), ("feat", "/x/homebrew/module.toml"));
    }

    #[test]
    fn deserialize_deleted_system() {
        let json = r#"{"deleted":"my_homebrew","path":"/x/local_system_configs/my_homebrew"}"#;
        let d: DeletedSystem = serde_json::from_str(json).unwrap();
        assert_eq!(d.deleted, "my_homebrew");
        assert_eq!(d.path, "/x/local_system_configs/my_homebrew");
    }
}
