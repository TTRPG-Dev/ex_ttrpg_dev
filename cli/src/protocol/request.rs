//! `Request`, one variant per command the engine understands, and the
//! answers a choice is sent with.

use serde::Serialize;

/// How a table choice is answered: `"roll"`, `{"pick": roll}`, or
/// `{"text": "..."}`.
#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "lowercase")]
pub(crate) enum TableAnswer {
    Roll,
    Pick(i64),
    Text(String),
}

/// How long an application lasts: an amount of one of the system's time
/// units, as the TOML `lasts` key takes it.
#[derive(Serialize, Debug, PartialEq)]
pub(crate) struct Lasts<'a> {
    pub(crate) amount: i64,
    pub(crate) unit: &'a str,
}

/// An event an application ends on, after that many of it, as the TOML
/// `ends_on` key takes it.
#[derive(Serialize, Debug, PartialEq)]
pub(crate) struct EndsOn<'a> {
    pub(crate) event: &'a str,
    pub(crate) after: i64,
}

/// What a sub-choice is answered with: a concept `selection`, or a table
/// `answer`. Flattened into the request, so exactly one of the two keys
/// is sent.
#[derive(Serialize, Debug, PartialEq)]
pub(crate) enum ChoiceAnswer<'a> {
    #[serde(rename = "selection")]
    Selection(&'a str),
    #[serde(rename = "answer")]
    Table(&'a TableAnswer),
}
//
// One `Request` variant per command the engine's dispatcher understands (see
// `apps/ttrpg_dev_cli/lib/cli/server.ex`), tagged by the `command` field via
// `#[serde(rename = ...)]`. Each command name string appears exactly once,
// on its variant.
//
// `characters.resolve_choice` has two argument shapes depending on whether
// the choice is scope-based (a feat/sub-choice) or progression-based (a
// leveling slot); both are modeled by one variant with the irrelevant fields
// skipped (a scope-based one is answered with a selection or, for a table
// choice, an `answer`; see [`ChoiceAnswer`]), built through the `resolve_choice_scope`/`resolve_choice_progression`
// constructors rather than two tags sharing the same rename string.
#[derive(Serialize)]
#[serde(tag = "command")]
pub(crate) enum Request<'a> {
    #[serde(rename = "roll")]
    Roll { dice: &'a str },

    #[serde(rename = "systems.list")]
    SystemsList,

    #[serde(rename = "systems.show")]
    SystemsShow {
        system: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        concept_type: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        concept_id: Option<&'a str>,
    },

    /// Optional fields left out are given library defaults (version) or
    /// omitted from the created module.toml.
    #[serde(rename = "systems.create")]
    SystemsCreate {
        name: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        version: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        publisher: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        family: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        series: Option<&'a str>,
    },

    /// Without `slug`, the engine picks the first free `<system>_copy_N`.
    #[serde(rename = "systems.copy")]
    SystemsCopy {
        system: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        slug: Option<&'a str>,
    },

    #[serde(rename = "systems.delete")]
    SystemsDelete { system: &'a str },

    /// The engine derives the type's ID from `name`.
    #[serde(rename = "systems.concept_type.add")]
    SystemsConceptTypeAdd {
        system: &'a str,
        name: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        display_template: Option<&'a str>,
    },

    #[serde(rename = "characters.gen")]
    CharactersGen { system: &'a str },

    /// Builds a character from a concept with fixed values (a creature)
    /// instead of rolling one; held unsaved under a `temp_id`, like `gen`.
    #[serde(rename = "characters.instantiate")]
    CharactersInstantiate {
        system: &'a str,
        concept_type: &'a str,
        concept_id: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        name: Option<&'a str>,
        display_mode: &'a str,
    },

    #[serde(rename = "characters.save")]
    CharactersSave { temp_id: &'a str },

    #[serde(rename = "characters.list")]
    CharactersList {
        #[serde(skip_serializing_if = "Option::is_none")]
        system: Option<&'a str>,
    },

    /// Without `slug`, the engine picks the first free `<character>_copy_N`.
    #[serde(rename = "characters.copy")]
    CharactersCopy {
        character: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        slug: Option<&'a str>,
    },

    #[serde(rename = "characters.delete")]
    CharactersDelete { character: &'a str },

    /// With `linked`, shows the character linked under that label instead.
    #[serde(rename = "characters.show")]
    CharactersShow {
        character: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        linked: Option<&'a str>,
        display_mode: &'a str,
    },

    /// Instantiates a concept (a creature) and embeds it in a saved
    /// character under `label`.
    #[serde(rename = "characters.link")]
    CharactersLink {
        character: &'a str,
        label: &'a str,
        concept_type: &'a str,
        concept_id: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        name: Option<&'a str>,
    },

    #[serde(rename = "characters.unlink")]
    CharactersUnlink { character: &'a str, label: &'a str },

    #[serde(rename = "characters.roll")]
    CharactersRoll {
        character: &'a str,
        roll: &'a str,
        concept: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        critical: Option<bool>,
        /// The source of a held spell to read a spell attack's bonus from.
        #[serde(skip_serializing_if = "Option::is_none")]
        source: Option<&'a str>,
    },

    #[serde(rename = "characters.award")]
    CharactersAward {
        character: &'a str,
        award: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        value: Option<serde_json::Value>,
        display_mode: &'a str,
    },

    #[serde(rename = "characters.level_up")]
    CharactersLevelUp {
        character: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        class: Option<&'a str>,
        display_mode: &'a str,
    },

    #[serde(rename = "characters.choices")]
    CharactersChoices {
        character: &'a str,
        display_mode: &'a str,
    },

    #[serde(rename = "characters.resolve_choice")]
    CharactersResolveChoice {
        character: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        scope_type: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        scope_id: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        choice: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        progression: Option<&'a str>,
        #[serde(skip_serializing_if = "Option::is_none")]
        value: Option<i64>,
        #[serde(flatten)]
        answer: ChoiceAnswer<'a>,
    },

    #[serde(rename = "characters.random_resolve")]
    CharactersRandomResolve {
        character: &'a str,
        display_mode: &'a str,
    },

    #[serde(rename = "characters.build_start")]
    CharactersBuildStart { system: &'a str, name: &'a str },

    #[serde(rename = "characters.build_select")]
    CharactersBuildSelect {
        temp_id: &'a str,
        concept_type: &'a str,
        concept_id: &'a str,
    },

    #[serde(rename = "characters.build_resolve_sub")]
    CharactersBuildResolveSub {
        temp_id: &'a str,
        scope_type: &'a str,
        scope_id: &'a str,
        choice: &'a str,
        #[serde(flatten)]
        answer: ChoiceAnswer<'a>,
    },

    #[serde(rename = "characters.build_finish")]
    CharactersBuildFinish { temp_id: &'a str },

    #[serde(rename = "characters.inventory")]
    CharactersInventory { character: &'a str },

    #[serde(rename = "characters.inventory.add")]
    CharactersInventoryAdd {
        character: &'a str,
        #[serde(rename = "type")]
        item_type: &'a str,
        id: &'a str,
        fields: serde_json::Value,
    },

    #[serde(rename = "characters.inventory.set")]
    CharactersInventorySet {
        character: &'a str,
        index: u64,
        field: &'a str,
        value: serde_json::Value,
    },

    #[serde(rename = "characters.spells")]
    CharactersSpells { character: &'a str },

    #[serde(rename = "characters.resources")]
    CharactersResources { character: &'a str },

    /// Spends `amount` of a resource; with `clamp`, stops at 0 and reports
    /// what was left over instead of refusing.
    #[serde(rename = "characters.resources.spend")]
    CharactersResourcesSpend {
        character: &'a str,
        resource: &'a str,
        amount: i64,
        #[serde(skip_serializing_if = "Option::is_none")]
        clamp: Option<bool>,
    },

    #[serde(rename = "characters.resources.restore")]
    CharactersResourcesRestore {
        character: &'a str,
        resource: &'a str,
        amount: i64,
    },

    /// Sets a resource's temporary pool (temporary hit points).
    #[serde(rename = "characters.resources.temp")]
    CharactersResourcesTemp {
        character: &'a str,
        resource: &'a str,
        amount: i64,
    },

    /// Triggers an event, such as a rest.
    #[serde(rename = "characters.event")]
    CharactersEvent { character: &'a str, event: &'a str },

    /// Applies a concept (a condition): `level` or `add_levels` for one with
    /// levels, `lasts` and `ends_on` in place of its own duration.
    #[serde(rename = "characters.apply")]
    CharactersApply {
        character: &'a str,
        concept_type: &'a str,
        concept_id: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        level: Option<i64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        add_levels: Option<i64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        lasts: Option<Lasts<'a>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        ends_on: Option<Vec<EndsOn<'a>>>,
    },

    #[serde(rename = "characters.remove")]
    CharactersRemove {
        character: &'a str,
        concept_type: &'a str,
        concept_id: &'a str,
    },

    #[serde(rename = "characters.pass_time")]
    CharactersPassTime {
        character: &'a str,
        amount: i64,
        unit: &'a str,
    },

    /// Performs a resource action, `during` naming the event under way for
    /// an action limited to events.
    #[serde(rename = "characters.perform")]
    CharactersPerform {
        character: &'a str,
        action: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        during: Option<&'a str>,
    },

    #[serde(rename = "characters.activate")]
    CharactersActivate {
        character: &'a str,
        verb: &'a str,
        items: &'a [&'a str],
        /// The class to prepare through; needed when more than one prepares.
        #[serde(skip_serializing_if = "Option::is_none")]
        class: Option<&'a str>,
    },
}

impl<'a> Request<'a> {
    /// A scope-based `resolve_choice` (a feat or sub-choice keyed by
    /// `scope_type`/`scope_id`), as opposed to a progression-based one.
    pub(crate) fn resolve_choice_scope(
        character: &'a str,
        scope: (&'a str, &'a str),
        choice: &'a str,
        answer: ChoiceAnswer<'a>,
    ) -> Self {
        let (scope_type, scope_id) = scope;
        Request::CharactersResolveChoice {
            character,
            scope_type: Some(scope_type),
            scope_id: Some(scope_id),
            choice: Some(choice),
            progression: None,
            value: None,
            answer,
        }
    }

    /// A building-choice `resolve_choice`: no scope, and `choice` names the
    /// concept type of a character building choice the character hasn't
    /// made, answered with a root decision selecting `selection`.
    pub(crate) fn resolve_building_choice(
        character: &'a str,
        choice: &'a str,
        selection: &'a str,
    ) -> Self {
        Request::CharactersResolveChoice {
            character,
            scope_type: None,
            scope_id: None,
            choice: Some(choice),
            progression: None,
            value: None,
            answer: ChoiceAnswer::Selection(selection),
        }
    }

    /// A progression-based `resolve_choice` (a leveling slot keyed by
    /// `progression`), as opposed to a scope-based one.
    pub(crate) fn resolve_choice_progression(
        character: &'a str,
        progression: &'a str,
        value: i64,
        selection: &'a str,
    ) -> Self {
        Request::CharactersResolveChoice {
            character,
            scope_type: None,
            scope_id: None,
            choice: None,
            progression: Some(progression),
            value: Some(value),
            answer: ChoiceAnswer::Selection(selection),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn to_value(req: &Request<'_>) -> serde_json::Value {
        serde_json::to_value(req).unwrap()
    }

    #[test]
    fn serializes_roll_and_systems_list_requests() {
        assert_eq!(
            to_value(&Request::Roll { dice: "3d6" }),
            serde_json::json!({"command": "roll", "dice": "3d6"})
        );
        assert_eq!(
            to_value(&Request::SystemsList),
            serde_json::json!({"command": "systems.list"})
        );
    }

    #[test]
    fn serializes_systems_show_requests() {
        assert_eq!(
            to_value(&Request::SystemsShow {
                system: "dnd_5e_srd",
                concept_type: None,
                concept_id: None
            }),
            serde_json::json!({"command": "systems.show", "system": "dnd_5e_srd"})
        );
        assert_eq!(
            to_value(&Request::SystemsShow {
                system: "dnd_5e_srd",
                concept_type: Some("skill"),
                concept_id: None
            }),
            serde_json::json!({
                "command": "systems.show",
                "system": "dnd_5e_srd",
                "concept_type": "skill"
            })
        );
        assert_eq!(
            to_value(&Request::SystemsShow {
                system: "dnd_5e_srd",
                concept_type: Some("race"),
                concept_id: Some("dwarf")
            }),
            serde_json::json!({
                "command": "systems.show",
                "system": "dnd_5e_srd",
                "concept_type": "race",
                "concept_id": "dwarf"
            })
        );
    }

    #[test]
    fn serializes_systems_create_request_omitting_unset_fields() {
        assert_eq!(
            to_value(&Request::SystemsCreate {
                name: "My Fantasy System",
                version: None,
                publisher: Some("Acme Games"),
                family: None,
                series: None,
            }),
            serde_json::json!({
                "command": "systems.create",
                "name": "My Fantasy System",
                "publisher": "Acme Games"
            })
        );
    }

    #[test]
    fn serializes_systems_copy_request() {
        assert_eq!(
            to_value(&Request::SystemsCopy {
                system: "dnd_5e_srd",
                slug: Some("my_dnd")
            }),
            serde_json::json!({"command": "systems.copy", "system": "dnd_5e_srd", "slug": "my_dnd"})
        );
        assert_eq!(
            to_value(&Request::SystemsCopy {
                system: "dnd_5e_srd",
                slug: None
            }),
            serde_json::json!({"command": "systems.copy", "system": "dnd_5e_srd"})
        );
    }

    #[test]
    fn serializes_systems_delete_request() {
        assert_eq!(
            to_value(&Request::SystemsDelete {
                system: "my_homebrew"
            }),
            serde_json::json!({"command": "systems.delete", "system": "my_homebrew"})
        );
    }

    #[test]
    fn serializes_systems_concept_type_add_request() {
        assert_eq!(
            to_value(&Request::SystemsConceptTypeAdd {
                system: "homebrew",
                name: "Feat",
                display_template: Some("{{name}}")
            }),
            serde_json::json!({
                "command": "systems.concept_type.add",
                "system": "homebrew",
                "name": "Feat",
                "display_template": "{{name}}"
            })
        );
        assert_eq!(
            to_value(&Request::SystemsConceptTypeAdd {
                system: "homebrew",
                name: "Feat",
                display_template: None
            }),
            serde_json::json!({"command": "systems.concept_type.add", "system": "homebrew", "name": "Feat"})
        );
    }

    #[test]
    fn serializes_characters_gen_and_save_requests() {
        assert_eq!(
            to_value(&Request::CharactersGen {
                system: "dnd_5e_srd"
            }),
            serde_json::json!({"command": "characters.gen", "system": "dnd_5e_srd"})
        );
        assert_eq!(
            to_value(&Request::CharactersSave { temp_id: "1" }),
            serde_json::json!({"command": "characters.save", "temp_id": "1"})
        );
    }

    #[test]
    fn serializes_link_requests_and_show_with_a_linked_label() {
        assert_eq!(
            to_value(&Request::CharactersLink {
                character: "elora",
                label: "wild_shape",
                concept_type: "creature",
                concept_id: "wolf",
                name: None,
            }),
            serde_json::json!({
                "command": "characters.link",
                "character": "elora",
                "label": "wild_shape",
                "concept_type": "creature",
                "concept_id": "wolf"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersUnlink {
                character: "elora",
                label: "wild_shape"
            }),
            serde_json::json!({"command": "characters.unlink", "character": "elora", "label": "wild_shape"})
        );
        assert_eq!(
            to_value(&Request::CharactersShow {
                character: "elora",
                linked: Some("wild_shape"),
                display_mode: "default"
            })["linked"],
            "wild_shape"
        );
    }

    #[test]
    fn serializes_characters_instantiate_requests_with_an_optional_name() {
        let request = |name| Request::CharactersInstantiate {
            system: "dnd_5e_srd",
            concept_type: "creature",
            concept_id: "wolf",
            name,
            display_mode: "default",
        };
        assert_eq!(
            to_value(&request(None)),
            serde_json::json!({
                "command": "characters.instantiate",
                "system": "dnd_5e_srd",
                "concept_type": "creature",
                "concept_id": "wolf",
                "display_mode": "default"
            })
        );
        assert_eq!(to_value(&request(Some("Grey Fang")))["name"], "Grey Fang");
    }

    #[test]
    fn serializes_characters_list_requests() {
        assert_eq!(
            to_value(&Request::CharactersList { system: None }),
            serde_json::json!({"command": "characters.list"})
        );
        assert_eq!(
            to_value(&Request::CharactersList {
                system: Some("dnd_5e_srd")
            }),
            serde_json::json!({"command": "characters.list", "system": "dnd_5e_srd"})
        );
    }

    #[test]
    fn serializes_characters_copy_request() {
        assert_eq!(
            to_value(&Request::CharactersCopy {
                character: "aria",
                slug: Some("aria_backup")
            }),
            serde_json::json!({"command": "characters.copy", "character": "aria", "slug": "aria_backup"})
        );
        assert_eq!(
            to_value(&Request::CharactersCopy {
                character: "aria",
                slug: None
            }),
            serde_json::json!({"command": "characters.copy", "character": "aria"})
        );
    }

    #[test]
    fn serializes_characters_delete_show_and_roll_requests() {
        assert_eq!(
            to_value(&Request::CharactersDelete {
                character: "thorin-stoneback"
            }),
            serde_json::json!({"command": "characters.delete", "character": "thorin-stoneback"})
        );
        assert_eq!(
            to_value(&Request::CharactersShow {
                character: "thorin-stoneback",
                linked: None,
                display_mode: "verbose"
            }),
            serde_json::json!({
                "command": "characters.show",
                "character": "thorin-stoneback",
                "display_mode": "verbose"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersRoll {
                character: "thorin-stoneback",
                roll: "skill_check",
                concept: "acrobatics",
                critical: None,
                source: None
            }),
            serde_json::json!({
                "command": "characters.roll",
                "character": "thorin-stoneback",
                "roll": "skill_check",
                "concept": "acrobatics"
            })
        );
    }

    #[test]
    fn serializes_a_resources_request() {
        assert_eq!(
            to_value(&Request::CharactersResources { character: "aria" }),
            serde_json::json!({"command": "characters.resources", "character": "aria"})
        );
    }

    #[test]
    fn serializes_table_play_requests() {
        assert_eq!(
            to_value(&Request::CharactersResourcesSpend {
                character: "aria",
                resource: "hit_points",
                amount: 44,
                clamp: Some(true)
            }),
            serde_json::json!({
                "command": "characters.resources.spend",
                "character": "aria",
                "resource": "hit_points",
                "amount": 44,
                "clamp": true
            })
        );
        assert_eq!(
            to_value(&Request::CharactersPerform {
                character: "aria",
                action: "death_save",
                during: None
            }),
            serde_json::json!({
                "command": "characters.perform",
                "character": "aria",
                "action": "death_save"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersEvent {
                character: "aria",
                event: "short_rest"
            }),
            serde_json::json!({
                "command": "characters.event",
                "character": "aria",
                "event": "short_rest"
            })
        );
    }

    #[test]
    fn serializes_an_apply_request_with_only_the_options_given() {
        assert_eq!(
            to_value(&Request::CharactersApply {
                character: "aria",
                concept_type: "condition",
                concept_id: "poisoned",
                level: None,
                add_levels: None,
                lasts: Some(Lasts {
                    amount: 1,
                    unit: "hour"
                }),
                ends_on: Some(vec![EndsOn {
                    event: "turn_end",
                    after: 10
                }]),
            }),
            serde_json::json!({
                "command": "characters.apply",
                "character": "aria",
                "concept_type": "condition",
                "concept_id": "poisoned",
                "lasts": {"amount": 1, "unit": "hour"},
                "ends_on": [{"event": "turn_end", "after": 10}]
            })
        );
    }

    #[test]
    fn serializes_a_critical_roll_request() {
        assert_eq!(
            to_value(&Request::CharactersRoll {
                character: "aria",
                roll: "weapon_damage",
                concept: "longsword",
                critical: Some(true),
                source: None
            }),
            serde_json::json!({
                "command": "characters.roll",
                "character": "aria",
                "roll": "weapon_damage",
                "concept": "longsword",
                "critical": true
            })
        );
    }

    #[test]
    fn serializes_characters_level_up_requests() {
        assert_eq!(
            to_value(&Request::CharactersLevelUp {
                character: "aria",
                class: None,
                display_mode: "default",
            }),
            serde_json::json!({
                "command": "characters.level_up",
                "character": "aria",
                "display_mode": "default",
            })
        );
        assert_eq!(
            to_value(&Request::CharactersLevelUp {
                character: "aria",
                class: Some("wizard"),
                display_mode: "default",
            }),
            serde_json::json!({
                "command": "characters.level_up",
                "character": "aria",
                "class": "wizard",
                "display_mode": "default",
            })
        );
    }

    #[test]
    fn serializes_characters_award_requests() {
        assert_eq!(
            to_value(&Request::CharactersAward {
                character: "thorin-stoneback",
                award: "level_up",
                value: None,
                display_mode: "default"
            }),
            serde_json::json!({
                "command": "characters.award",
                "character": "thorin-stoneback",
                "award": "level_up",
                "display_mode": "default"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersAward {
                character: "thorin-stoneback",
                award: "experience_points",
                value: Some(serde_json::json!(300)),
                display_mode: "default"
            }),
            serde_json::json!({
                "command": "characters.award",
                "character": "thorin-stoneback",
                "award": "experience_points",
                "value": 300,
                "display_mode": "default"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersAward {
                character: "thorin-stoneback",
                award: "feat",
                value: Some(serde_json::json!("alert")),
                display_mode: "default"
            }),
            serde_json::json!({
                "command": "characters.award",
                "character": "thorin-stoneback",
                "award": "feat",
                "value": "alert",
                "display_mode": "default"
            })
        );
    }

    #[test]
    fn serializes_characters_choices_and_resolve_choice_requests() {
        assert_eq!(
            to_value(&Request::CharactersChoices {
                character: "thorin-stoneback",
                display_mode: "default"
            }),
            serde_json::json!({
                "command": "characters.choices",
                "character": "thorin-stoneback",
                "display_mode": "default"
            })
        );
        assert_eq!(
            to_value(&Request::resolve_choice_progression(
                "thorin-stoneback",
                "hp_per_level",
                7,
                "rolled"
            )),
            serde_json::json!({
                "command": "characters.resolve_choice",
                "character": "thorin-stoneback",
                "progression": "hp_per_level",
                "value": 7,
                "selection": "rolled"
            })
        );
        assert_eq!(
            to_value(&Request::resolve_choice_scope(
                "thorin-stoneback",
                ("feat", "ability_score_improvement"),
                "asi_point_1",
                ChoiceAnswer::Selection("strength")
            )),
            serde_json::json!({
                "command": "characters.resolve_choice",
                "character": "thorin-stoneback",
                "scope_type": "feat",
                "scope_id": "ability_score_improvement",
                "choice": "asi_point_1",
                "selection": "strength"
            })
        );
    }

    #[test]
    fn serializes_build_resolve_sub_table_answers() {
        for (answer, json) in [
            (TableAnswer::Pick(3), serde_json::json!({"pick": 3})),
            (
                TableAnswer::Text("My own words.".to_string()),
                serde_json::json!({"text": "My own words."}),
            ),
        ] {
            assert_eq!(
                to_value(&Request::CharactersBuildResolveSub {
                    temp_id: "1",
                    scope_type: "background",
                    scope_id: "acolyte",
                    choice: "bond",
                    answer: ChoiceAnswer::Table(&answer)
                }),
                serde_json::json!({
                    "command": "characters.build_resolve_sub",
                    "temp_id": "1",
                    "scope_type": "background",
                    "scope_id": "acolyte",
                    "choice": "bond",
                    "answer": json
                })
            );
        }
    }

    #[test]
    fn serializes_a_table_answer_in_place_of_a_selection() {
        assert_eq!(
            to_value(&Request::resolve_choice_scope(
                "thorin-stoneback",
                ("background", "acolyte"),
                "bond",
                ChoiceAnswer::Table(&TableAnswer::Roll)
            )),
            serde_json::json!({
                "command": "characters.resolve_choice",
                "character": "thorin-stoneback",
                "scope_type": "background",
                "scope_id": "acolyte",
                "choice": "bond",
                "answer": "roll"
            })
        );
    }

    #[test]
    fn serializes_characters_random_resolve_and_build_start_requests() {
        assert_eq!(
            to_value(&Request::CharactersRandomResolve {
                character: "thorin-stoneback",
                display_mode: "default"
            }),
            serde_json::json!({
                "command": "characters.random_resolve",
                "character": "thorin-stoneback",
                "display_mode": "default"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersBuildStart {
                system: "dnd_5e_srd",
                name: "Thorin Stoneback"
            }),
            serde_json::json!({
                "command": "characters.build_start",
                "system": "dnd_5e_srd",
                "name": "Thorin Stoneback"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersBuildSelect {
                temp_id: "1",
                concept_type: "class",
                concept_id: "cleric"
            }),
            serde_json::json!({
                "command": "characters.build_select",
                "temp_id": "1",
                "concept_type": "class",
                "concept_id": "cleric"
            })
        );
    }

    #[test]
    fn serializes_characters_build_resolve_sub_and_finish_requests() {
        assert_eq!(
            to_value(&Request::CharactersBuildResolveSub {
                temp_id: "1",
                scope_type: "class",
                scope_id: "cleric",
                choice: "skill_proficiency_1",
                answer: ChoiceAnswer::Selection("history")
            }),
            serde_json::json!({
                "command": "characters.build_resolve_sub",
                "temp_id": "1",
                "scope_type": "class",
                "scope_id": "cleric",
                "choice": "skill_proficiency_1",
                "selection": "history"
            })
        );
        assert_eq!(
            to_value(&Request::CharactersBuildFinish { temp_id: "1" }),
            serde_json::json!({"command": "characters.build_finish", "temp_id": "1"})
        );
    }

    #[test]
    fn serializes_inventory_requests() {
        assert_eq!(
            to_value(&Request::CharactersInventory {
                character: "thorin-stoneback"
            }),
            serde_json::json!({"command": "characters.inventory", "character": "thorin-stoneback"})
        );
        assert_eq!(
            to_value(&Request::CharactersInventoryAdd {
                character: "thorin-stoneback",
                item_type: "equipment",
                id: "chain_mail",
                fields: serde_json::json!({"equipped": true})
            }),
            serde_json::json!({
                "command": "characters.inventory.add",
                "character": "thorin-stoneback",
                "type": "equipment",
                "id": "chain_mail",
                "fields": {"equipped": true}
            })
        );
        assert_eq!(
            to_value(&Request::CharactersInventorySet {
                character: "thorin-stoneback",
                index: 0,
                field: "equipped",
                value: serde_json::json!(true)
            }),
            serde_json::json!({
                "command": "characters.inventory.set",
                "character": "thorin-stoneback",
                "index": 0,
                "field": "equipped",
                "value": true
            })
        );
    }

    #[test]
    fn serializes_spells_and_activate_requests() {
        assert_eq!(
            to_value(&Request::CharactersSpells {
                character: "thorin-stoneback"
            }),
            serde_json::json!({"command": "characters.spells", "character": "thorin-stoneback"})
        );
        let items = ["bless", "cure_wounds"];
        assert_eq!(
            to_value(&Request::CharactersActivate {
                character: "thorin-stoneback",
                verb: "prepare",
                items: &items,
                class: None
            }),
            serde_json::json!({
                "command": "characters.activate",
                "character": "thorin-stoneback",
                "verb": "prepare",
                "items": ["bless", "cure_wounds"]
            })
        );
        assert_eq!(
            to_value(&Request::CharactersActivate {
                character: "thorin-stoneback",
                verb: "prepare",
                items: &items,
                class: Some("cleric")
            }),
            serde_json::json!({
                "command": "characters.activate",
                "character": "thorin-stoneback",
                "verb": "prepare",
                "items": ["bless", "cure_wounds"],
                "class": "cleric"
            })
        );
    }
}
