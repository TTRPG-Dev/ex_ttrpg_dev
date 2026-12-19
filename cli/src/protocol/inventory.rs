//! A character's inventory, and an item's refusal to be activated.

use serde::Deserialize;

#[derive(Deserialize)]
pub(crate) struct InventoryResponse {
    pub(crate) inventory: Vec<InventoryItemData>,
    /// Set when an activation was refused and cost the character its
    /// `on_refused` consequence, which the engine has saved (#285). A
    /// refusal that changed nothing is an error response instead.
    pub(crate) refused: Option<Refusal>,
}

/// An item that refused to be activated (equipped, attuned, prepared)
/// because the character didn't meet its requirement.
#[derive(Deserialize)]
pub(crate) struct Refusal {
    pub(crate) name: String,
    pub(crate) field: String,
    pub(crate) consequence: RefusalConsequence,
}

/// The concept the refusal applied to the character. It may also lower
/// the concept's level, or end it.
#[derive(Deserialize)]
pub(crate) struct RefusalConsequence {
    pub(crate) name: String,
    /// The concept's level before it; `None` when the character didn't
    /// have it, and for a concept without levels.
    pub(crate) level_before: Option<u64>,
    /// The concept's level after it; `None` when it ended, and for a
    /// concept without levels.
    pub(crate) level: Option<u64>,
}

#[derive(Deserialize)]
pub(crate) struct InventoryItemData {
    pub(crate) index: usize,
    pub(crate) concept_type: String,
    pub(crate) concept_id: String,
    pub(crate) fields: serde_json::Value,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deserialize_inventory_response() {
        let json = r#"{"inventory":[{"index":0,"concept_type":"weapon","concept_id":"shortsword","fields":{"equipped":true}}]}"#;
        let r: InventoryResponse = serde_json::from_str(json).unwrap();
        assert_eq!(r.inventory.len(), 1);
        assert_eq!(r.inventory[0].concept_id, "shortsword");
        assert_eq!(r.inventory[0].fields["equipped"], true);
    }

    #[test]
    fn deserialize_inventory_response_without_refusal() {
        let r: InventoryResponse = serde_json::from_str(r#"{"inventory":[]}"#).unwrap();
        assert!(r.refused.is_none());
    }

    #[test]
    fn deserialize_inventory_response_with_refusal() {
        let json = r#"{"inventory":[],"refused":{
            "concept_type":"equipment","concept_id":"naveket","name":"Naveket","field":"attuned",
            "consequence":{"concept_type":"condition","concept_id":"exhaustion","name":"Exhaustion","level_before":1,"level":2}}}"#;
        let r: InventoryResponse = serde_json::from_str(json).unwrap();
        let refused = r.refused.unwrap();
        let read = (
            refused.name.as_str(),
            refused.field.as_str(),
            refused.consequence.name.as_str(),
            (refused.consequence.level_before, refused.consequence.level),
        );
        assert_eq!(
            read,
            ("Naveket", "attuned", "Exhaustion", (Some(1), Some(2)))
        );
    }
}
