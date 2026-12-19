//! A character's inventory, and an item's refusal to be activated.

use crate::protocol::{InventoryItemData, InventoryResponse, Refusal};

/// An item's refusal to be activated, and what the attempt cost: the
/// concept applied (with its level after it when it has levels), or, for
/// a consequence that takes levels away, lowered or ended.
pub(crate) fn format_refusal(r: &Refusal) -> String {
    let name = &r.consequence.name;
    let consequence = match (r.consequence.level_before, r.consequence.level) {
        (None, None) => format!("{name} applied."),
        (Some(_), None) => format!("{name} removed."),
        (Some(before), Some(after)) if after < before => {
            format!("{name} reduced to level {after}.")
        }
        (_, Some(after)) => format!("{name} applied (now level {after})."),
    };
    format!(
        "{} refuses: the character doesn't meet its requirement to set {}.\n{consequence}\n",
        r.name, r.field
    )
}

/// A changed inventory, after the refusal that changed the character
/// instead of the item, if there was one.
pub(crate) fn print_inventory_response(r: &InventoryResponse) {
    if let Some(refused) = &r.refused {
        print!("{}", format_refusal(refused));
    }
    print_inventory(&r.inventory);
}

pub(crate) fn print_inventory(inventory: &[InventoryItemData]) {
    if inventory.is_empty() {
        println!("Inventory: (empty)");
        return;
    }
    println!(
        "Inventory ({} item{}):",
        inventory.len(),
        if inventory.len() == 1 { "" } else { "s" }
    );
    for item in inventory {
        let fields_str = item
            .fields
            .as_object()
            .map(|m| {
                m.iter()
                    .map(|(k, v)| format!("{k}: {v}"))
                    .collect::<Vec<_>>()
                    .join("  ")
            })
            .unwrap_or_default();
        println!(
            "  [{}] {}/{}  {}",
            item.index, item.concept_type, item.concept_id, fields_str
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::*;

    /// Naveket's refusal, costing Exhaustion with the given level before
    /// and after.
    fn refusal((level_before, level): (Option<u64>, Option<u64>)) -> Refusal {
        Refusal {
            name: "Naveket".to_string(),
            field: "attuned".to_string(),
            consequence: RefusalConsequence {
                name: "Exhaustion".to_string(),
                level_before,
                level,
            },
        }
    }

    #[test]
    fn refusal_names_the_item_field_and_consequence() {
        let levels: [(Option<u64>, Option<u64>); 5] = [
            (None, Some(1)),
            (Some(1), Some(2)),
            (None, None),
            (Some(2), Some(1)),
            (Some(1), None),
        ];
        let formatted: Vec<String> = levels
            .into_iter()
            .map(|levels| format_refusal(&refusal(levels)))
            .collect();
        assert!(formatted[0].starts_with(
            "Naveket refuses: the character doesn't meet its requirement to set attuned.\n"
        ));
        let consequences: Vec<&str> = formatted
            .iter()
            .filter_map(|text| text.lines().nth(1))
            .collect();
        assert_eq!(
            consequences,
            [
                "Exhaustion applied (now level 1).",
                "Exhaustion applied (now level 2).",
                "Exhaustion applied.",
                "Exhaustion reduced to level 1.",
                "Exhaustion removed.",
            ]
        );
    }
}
