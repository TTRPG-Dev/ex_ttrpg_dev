//! Roll results: plain dice, and a character's rolls with their modifiers.

use serde::Deserialize;

#[derive(Deserialize)]
pub(crate) struct RollResult {
    pub(crate) results: Vec<DiceResult>,
}

#[derive(Deserialize)]
pub(crate) struct DiceResult {
    pub(crate) spec: String,
    pub(crate) rolls: Vec<i64>,
    pub(crate) total: i64,
}

/// One of a character's rolls, with the roll modifiers in effect for it.
#[derive(Deserialize)]
pub(crate) struct ConceptRollResult {
    pub(crate) concept_name: String,
    pub(crate) roll_name: String,
    /// The source a spell attack read its bonus from (the class the spell
    /// was learned through). Absent from an engine older than #222.
    #[serde(default)]
    pub(crate) source: Option<RollSource>,
    pub(crate) dice: String,
    /// The kept dice as they count, after rerolls and minimums.
    pub(crate) rolls: Vec<i64>,
    /// The dice by part: a damage roll's typed entries, or one untyped
    /// part. Absent from an engine older than #219.
    #[serde(default)]
    pub(crate) parts: Vec<RollPart>,
    pub(crate) bonus: i64,
    pub(crate) total: i64,
    pub(crate) mode: RollMode,
    /// The roll advantage or disadvantage didn't keep.
    pub(crate) dropped: Option<DroppedRoll>,
    pub(crate) rerolls: Vec<Reroll>,
    /// `None` for a roll without criticals.
    pub(crate) critical: Option<bool>,
    pub(crate) modifiers: Vec<RollModifier>,
    /// Modifiers that apply only in a situation the player judges: shown,
    /// not applied.
    pub(crate) situational: Vec<RollModifier>,
    /// What each bonus or penalty dice modifier rolled; `total` includes
    /// them, `rolls` doesn't. Absent from an engine older than #300.
    #[serde(default)]
    pub(crate) extra_dice: Vec<ExtraDice>,
}

/// Where a roll read its bonus from: a spell's source.
#[derive(Deserialize)]
pub(crate) struct RollSource {
    pub(crate) name: String,
}

/// One part of a roll's dice, such as a weapon's 1d8 slashing.
#[derive(Deserialize)]
pub(crate) struct RollPart {
    pub(crate) dice: String,
    /// The damage type, for a typed entry.
    #[serde(rename = "type")]
    pub(crate) part_type: Option<String>,
    pub(crate) rolls: Vec<i64>,
    pub(crate) total: i64,
}

/// The dice a `bonus_dice` or `penalty_dice` modifier rolled. The engine
/// also sends their signed `total` and `source`, which the display doesn't
/// need: its applied modifiers already name the source.
#[derive(Deserialize)]
pub(crate) struct ExtraDice {
    pub(crate) kind: String,
    pub(crate) dice: String,
    pub(crate) rolls: Vec<i64>,
}

#[derive(Deserialize, Debug, PartialEq, Eq, Clone, Copy)]
#[serde(rename_all = "lowercase")]
pub(crate) enum RollMode {
    Normal,
    Advantage,
    Disadvantage,
}

#[derive(Deserialize)]
pub(crate) struct DroppedRoll {
    pub(crate) rolls: Vec<i64>,
    pub(crate) total: i64,
}

#[derive(Deserialize)]
pub(crate) struct Reroll {
    pub(crate) from: i64,
    pub(crate) to: i64,
}

#[derive(Deserialize)]
pub(crate) struct RollModifier {
    pub(crate) kind: String,
    pub(crate) value: Option<ModifierValue>,
    #[serde(default)]
    pub(crate) situation: Option<String>,
    pub(crate) source: ModifierSource,
}

/// A roll modifier's value: a whole number, or dice notation for the
/// dice kinds ("1d4").
#[derive(Deserialize, Debug, PartialEq, Eq, Clone)]
#[serde(untagged)]
pub(crate) enum ModifierValue {
    Number(i64),
    Dice(String),
}

/// The concept that declares a roll modifier.
#[derive(Deserialize)]
pub(crate) struct ModifierSource {
    pub(crate) name: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deserializes_a_roll_result_with_modifiers() {
        let r: ConceptRollResult = serde_json::from_value(serde_json::json!({
            "concept_name": "Stealth",
            "roll_name": "Skill Check",
            "dice": "1d20",
            "rolls": [10],
            "bonus": 3,
            "total": 13,
            "mode": "disadvantage",
            "dropped": {"rolls": [18], "total": 21},
            "rerolls": [{"from": 1, "to": 6}],
            "critical": null,
            "modifiers": [{
                "kind": "minimum_die",
                "value": 10,
                "source": {"type": "class", "id": "rogue", "name": "Rogue"}
            }],
            "situational": [{
                "kind": "advantage",
                "value": null,
                "situation": "against poison",
                "source": {"type": "race", "id": "dwarf", "name": "Dwarf"}
            }]
        }))
        .unwrap();
        assert_eq!(
            (r.mode, r.dropped.as_ref().map(|d| d.total), r.critical),
            (RollMode::Disadvantage, Some(21), None)
        );
        assert_eq!(
            (
                r.modifiers[0].source.name.as_str(),
                r.modifiers[0].value.clone(),
                r.situational[0].situation.as_deref(),
                r.extra_dice.len()
            ),
            (
                "Rogue",
                Some(ModifierValue::Number(10)),
                Some("against poison"),
                0
            )
        );
    }

    #[test]
    fn deserializes_a_roll_result_with_typed_parts() {
        let r: ConceptRollResult = serde_json::from_value(serde_json::json!({
            "concept_name": "Longsword",
            "roll_name": "Weapon Damage",
            "dice": "2d8",
            "rolls": [3, 6],
            "parts": [{"dice": "2d8", "type": "slashing", "rolls": [3, 6], "total": 9}],
            "bonus": 2,
            "total": 11,
            "mode": "normal",
            "dropped": null,
            "rerolls": [],
            "critical": true,
            "modifiers": [],
            "situational": []
        }))
        .unwrap();
        assert_eq!(
            (
                r.parts[0].part_type.as_deref(),
                r.parts[0].total,
                r.critical
            ),
            (Some("slashing"), 9, Some(true))
        );
    }

    #[test]
    fn deserializes_a_roll_result_with_extra_dice() {
        let r: ConceptRollResult = serde_json::from_value(serde_json::json!({
            "concept_name": "Wisdom",
            "roll_name": "Saving Throw",
            "dice": "1d20",
            "rolls": [12],
            "bonus": 2,
            "total": 17,
            "mode": "normal",
            "dropped": null,
            "rerolls": [],
            "critical": null,
            "modifiers": [{
                "kind": "bonus_dice",
                "value": "1d4",
                "source": {"type": "condition", "id": "blessed", "name": "Blessed"}
            }],
            "situational": [],
            "extra_dice": [{
                "kind": "bonus_dice",
                "dice": "1d4",
                "rolls": [3],
                "total": 3,
                "source": {"type": "condition", "id": "blessed", "name": "Blessed"}
            }]
        }))
        .unwrap();
        assert_eq!(
            r.modifiers[0].value,
            Some(ModifierValue::Dice("1d4".to_string()))
        );
        assert_eq!(
            (r.extra_dice[0].dice.as_str(), r.extra_dice[0].rolls.clone()),
            ("1d4", vec![3])
        );
    }

    #[test]
    fn deserialize_roll_result_structure() {
        let json = r#"{"results":[{"spec":"2d6","rolls":[3,4],"total":7}]}"#;
        let r: RollResult = serde_json::from_str(json).unwrap();
        assert_eq!(r.results.len(), 1);
        assert_eq!(r.results[0].spec, "2d6");
    }

    #[test]
    fn deserialize_roll_result_values() {
        let json = r#"{"results":[{"spec":"2d6","rolls":[3,4],"total":7}]}"#;
        let r: RollResult = serde_json::from_str(json).unwrap();
        assert_eq!(r.results[0].rolls, vec![3, 4]);
        assert_eq!(r.results[0].total, 7);
    }
}
