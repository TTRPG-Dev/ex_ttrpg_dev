//! A rule system's details, its concepts, and one concept's detail.

use crate::protocol::{
    ConceptDetail, ConceptFields, ConceptsList, ContributeEntry, RequiredChoice, SystemInfo,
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
    println!("{}:", cl.concept_type);
    for c in &cl.concepts {
        println!("  {}: {}", c.id, c.name);
    }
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
