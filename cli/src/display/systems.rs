//! A rule system's details, its concepts, and one concept's detail.

use std::collections::BTreeMap;

use crate::protocol::{
    ConceptDetail, ConceptFields, ConceptsList, ContributeEntry, RequiredChoice, SchemaField,
    SystemInfo,
};

pub(crate) fn print_system_info(info: SystemInfo) {
    println!("Name:    {}", info.name);
    println!("Slug:    {}", info.slug);
    println!("Version: {}", info.version);
    if let Some(p) = &info.publisher {
        println!("Publisher: {p}");
    }
    if let Some(f) = &info.family {
        println!("Family: {f}");
    }
    if let Some(s) = &info.series {
        println!("Series: {s}");
    }
    if let Some(cts) = &info.concept_types {
        println!("\nConcept Types:");
        for ct in cts {
            println!("  {}: {}", ct.id, ct.name);
        }
    }
}

pub(crate) fn print_concepts_list(cl: &ConceptsList) {
    print!("{}", format_concepts_list(cl));
}

/// The type's name and ID, its level field, its schema's fields (what a
/// new concept of it holds), then its concepts.
fn format_concepts_list(cl: &ConceptsList) -> String {
    let mut out = format!("{} ({})\n", cl.name, cl.concept_type);
    if let Some(level_field) = &cl.level_field {
        out.push_str(&format!("Level field: {level_field}\n"));
    }
    out.push_str("\nFields:\n");
    if cl.fields.is_empty() {
        out.push_str("  (none)\n");
    }
    push_fields(&mut out, &cl.fields, 1);
    out.push_str("\nConcepts:\n");
    for c in &cl.concepts {
        out.push_str(&format!("  {}: {}\n", c.id, c.name));
    }
    out
}

/// One line per field, sorted by name, a table's keys (or a list of
/// tables' keys) indented under it.
fn push_fields(out: &mut String, fields: &BTreeMap<String, SchemaField>, depth: usize) {
    for (name, field) in fields {
        let label = field
            .label
            .as_ref()
            .map(|l| format!(" ({l})"))
            .unwrap_or_default();
        out.push_str(&format!(
            "{}{name}{label}: {}\n",
            "  ".repeat(depth),
            describe_field(field)
        ));
        push_fields(out, table_keys(field), depth + 1);
    }
}

/// A table's keys, or those of a list's table elements (a weapon's
/// damage parts), however deep the list nests.
fn table_keys(field: &SchemaField) -> &BTreeMap<String, SchemaField> {
    match &field.of {
        Some(of) => table_keys(of),
        None => &field.fields,
    }
}

/// A field's type, whether it's required, then what narrows it: a
/// number's bounds, an enum's values. A concept's type and a list's
/// element are part of the type.
fn describe_field(field: &SchemaField) -> String {
    let mut text = match (field.field_type.as_str(), &field.concept_type, &field.of) {
        ("concept", Some(ct), _) => format!("concept ({ct})"),
        ("list", _, Some(of)) => format!("list of {}", describe_field(of)),
        (other, _, _) => other.to_string(),
    };
    if field.required {
        text.push_str(", required");
    }
    match (field.min, field.max) {
        (Some(min), Some(max)) => text.push_str(&format!(", {min} to {max}")),
        (Some(min), None) => text.push_str(&format!(", at least {min}")),
        (None, Some(max)) => text.push_str(&format!(", at most {max}")),
        (None, None) => {}
    }
    if !field.values.is_empty() {
        text.push_str(&format!(", one of: {}", field.values.join(", ")));
    }
    text
}

fn format_list_field(label: &str, values: &[String]) -> Option<String> {
    if values.is_empty() {
        None
    } else {
        Some(format!("{label}: {}", values.join(", ")))
    }
}

fn format_choice_entry(id: &str, choice: &RequiredChoice) -> String {
    let name = choice
        .name
        .clone()
        .unwrap_or_else(|| id.to_string())
        .replace('_', " ");
    let count = choice.count.unwrap_or(1);
    let from = if choice.options.is_empty() {
        format!("all {}", choice.choice_type.as_deref().unwrap_or("?"))
    } else {
        format!("{} option(s)", choice.options.len())
    };
    format!("  • {name} (pick {count} from {from})")
}

fn format_contribute_entry(c: &ContributeEntry) -> String {
    match &c.when {
        Some(w) => format!("  • {}: {} (when {})", c.target, c.value, w),
        None => format!("  • {}: {}", c.target, c.value),
    }
}

fn format_required_choices(fields: &ConceptFields) -> Vec<String> {
    fields
        .choices
        .iter()
        .filter(|(_, choice)| choice.required)
        .map(|(id, choice)| format_choice_entry(id, choice))
        .collect()
}

pub(crate) fn format_concept_detail(detail: &ConceptDetail) -> String {
    let f = &detail.fields;
    let name = f.name.as_deref().unwrap_or(&detail.concept_type);
    let mut lines = vec![format!("=== {name} ===")];
    lines.extend(
        f.hit_die
            .as_deref()
            .filter(|s| !s.is_empty())
            .map(|s| format!("Hit die: {s}")),
    );
    lines.extend(format_list_field("Armor", &f.armor_proficiencies));
    lines.extend(format_list_field("Weapons", &f.weapon_proficiencies));
    lines.extend(format_list_field("Languages", &f.languages));
    lines.extend(format_list_field("Resistances", &f.damage_resistances));
    if !f.contributes.is_empty() {
        lines.push("Contributes:".to_string());
        lines.extend(f.contributes.iter().map(format_contribute_entry));
    }
    let required = format_required_choices(f);
    if !required.is_empty() {
        lines.push("Choices to make:".to_string());
        lines.extend(required);
    }
    lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::ConceptSummary;

    fn field(json: serde_json::Value) -> SchemaField {
        serde_json::from_value(json).unwrap()
    }

    fn list(level_field: Option<&str>, fields: BTreeMap<String, SchemaField>) -> ConceptsList {
        ConceptsList {
            concept_type: "spell".to_string(),
            name: "Spell".to_string(),
            level_field: level_field.map(str::to_string),
            fields,
            concepts: vec![ConceptSummary {
                id: "fireball".to_string(),
                name: "Fireball".to_string(),
            }],
        }
    }

    #[test]
    fn a_concept_type_shows_its_level_field_fields_and_concepts() {
        let fields = BTreeMap::from([
            (
                "spell_level".to_string(),
                field(serde_json::json!({"type": "integer", "required": true,
                    "label": "Spell Level", "min": 0, "max": 9})),
            ),
            (
                "school".to_string(),
                field(serde_json::json!({"type": "enum", "required": true,
                    "values": ["evocation", "illusion"]})),
            ),
            (
                "classes".to_string(),
                field(serde_json::json!({"type": "list", "required": false,
                    "of": {"type": "concept", "required": false, "concept_type": "class"}})),
            ),
        ]);
        assert_eq!(
            format_concepts_list(&list(Some("spell_level"), fields)),
            "Spell (spell)\n\
             Level field: spell_level\n\
             \n\
             Fields:\n  \
             classes: list of concept (class)\n  \
             school: enum, required, one of: evocation, illusion\n  \
             spell_level (Spell Level): integer, required, 0 to 9\n\
             \n\
             Concepts:\n  \
             fireball: Fireball\n"
        );
    }

    #[test]
    fn a_table_field_lists_its_keys_under_it() {
        let fields = BTreeMap::from([(
            "cost".to_string(),
            field(
                serde_json::json!({"type": "table", "required": false, "fields": {
                    "amount": {"type": "number", "required": true, "min": 0.5},
                    "currency": {"type": "concept", "required": false, "concept_type": "currency"}
                }}),
            ),
        )]);
        let out = format_concepts_list(&list(None, fields));
        assert!(!out.contains("Level field"));
        assert!(out.contains(
            "Fields:\n  cost: table\n    amount: number, required, at least 0.5\n    \
             currency: concept (currency)\n"
        ));
    }

    #[test]
    fn a_list_of_tables_lists_the_tables_keys_under_it() {
        let fields = BTreeMap::from([(
            "damages".to_string(),
            field(
                serde_json::json!({"type": "list", "required": false, "of": {
                    "type": "table", "required": false,
                    "fields": {"dice": {"type": "dice", "required": true}}
                }}),
            ),
        )]);
        assert!(
            format_concepts_list(&list(None, fields))
                .contains("Fields:\n  damages: list of table\n    dice: dice, required\n")
        );
    }

    #[test]
    fn a_type_without_a_schema_says_it_has_no_fields() {
        assert!(format_concepts_list(&list(None, BTreeMap::new())).contains("Fields:\n  (none)\n"));
    }
}
