//! Display helpers — functions that format and print engine responses to stdout.
//!
//! Also provides `page_output` for piping long content through the system pager.

use crate::protocol::{
    CharacterData, CharacterListCategory, CharacterSummary, ChoiceEntry, ClassLevelEntry,
    ConceptDetail, ConceptFields, ConceptRollResult, ConceptsList, ContributeEntry, ExtraDice,
    InstanceSection, InventoryItemData, InventoryResponse, LinkedCharacterEntry, ModifierValue,
    PendingChoice, PreparationStateResponse, Refusal, RequiredChoice, RollMode, RollModifier,
    SelectedConcept, SystemInfo,
};

/// One of the character's choices. A concept attributed but not applied
/// (a drow's race, whose mechanics its stat block already includes) is
/// marked as identity only.
fn format_choice(choice: &ChoiceEntry) -> String {
    let marker = if choice.attributed {
        " (identity only)"
    } else {
        ""
    };
    format!("{}: {}{}\n", choice.type_name, choice.value, marker)
}

pub(crate) fn format_character(c: &CharacterData) -> String {
    use std::fmt::Write;
    let mut out = format_header(c);
    writeln!(out, "System: {}", c.rule_system).unwrap();
    if let Some(instance) = &c.instance {
        out.push_str(&format_instance_details(instance));
    }
    if !c.class_levels.is_empty() {
        writeln!(out, "Levels: {}", format_class_levels(&c.class_levels)).unwrap();
    }
    for choice in &c.choices {
        out.push_str(&format_choice(choice));
    }
    out.push_str(&format_character_lists(&c.character_lists));
    out.push_str(&format_selected_concepts(&c.selected_concepts));
    out.push_str(&format_linked_characters(&c.linked_characters));
    if let Some(instance) = &c.instance {
        out.push_str(&format_instance_sections(instance));
    }
    for ct in &c.concept_types {
        writeln!(out, "\n{}s:", ct.name).unwrap();
        for concept in &ct.concepts {
            let fields: Vec<String> = concept
                .fields
                .iter()
                .map(|f| format!("{}: {}", f.name, f.value))
                .collect();
            writeln!(out, "  {}: {}", concept.name, fields.join("  ")).unwrap();
        }
    }
    writeln!(out).unwrap();
    out
}

/// The sheet's title line, "── Name (slug) ──", and for a linked
/// character's sheet, whose it is: "Linked to Elora (elora) as wild_shape".
fn format_header(c: &CharacterData) -> String {
    use std::fmt::Write;
    let mut out = match &c.slug {
        Some(slug) => format!("\n── {} ({}) ──\n", c.name, slug),
        None => format!("\n── {} ──\n", c.name),
    };
    if let Some(from) = &c.linked_from {
        writeln!(
            out,
            "Linked to {} ({}) as {}",
            from.name, from.character, from.label
        )
        .unwrap();
    }
    out
}

/// "Linked characters:", then each link: "  familiar: Biscuit (Mastiff)",
/// naming the concept only when the linked character was renamed.
fn format_linked_characters(links: &[LinkedCharacterEntry]) -> String {
    use std::fmt::Write;
    if links.is_empty() {
        return String::new();
    }
    let mut out = String::from("Linked characters:\n");
    for link in links {
        match &link.instance_of {
            Some(concept) if *concept != link.name => {
                writeln!(out, "  {}: {} ({concept})", link.label, link.name).unwrap()
            }
            _ => writeln!(out, "  {}: {}", link.label, link.name).unwrap(),
        }
    }
    out
}

/// "Creature: Wolf", then each of the concept's details, indented under it.
fn format_instance_details(instance: &InstanceSection) -> String {
    use std::fmt::Write;
    let mut out = format!("{}: {}\n", instance.concept_type_name, instance.name);
    for detail in &instance.details {
        writeln!(out, "  {}: {}", detail.label, detail.value).unwrap();
    }
    out
}

/// Each section of named entries (traits, actions), stat-block style:
/// "  Bite. Melee Weapon Attack: ...".
fn format_instance_sections(instance: &InstanceSection) -> String {
    use std::fmt::Write;
    let mut out = String::new();
    for section in &instance.sections {
        writeln!(out, "\n{}:", section.label).unwrap();
        for item in &section.items {
            if item.description.is_empty() {
                writeln!(out, "  {}", item.name).unwrap();
            } else {
                writeln!(out, "  {}. {}", item.name, item.description).unwrap();
            }
        }
    }
    out
}

/// "Wizard 2 / Rogue 1": each class with its level, in the engine's order.
fn format_class_levels(levels: &[ClassLevelEntry]) -> String {
    levels
        .iter()
        .map(|l| format!("{} {}", l.name, l.level))
        .collect::<Vec<_>>()
        .join(" / ")
}

pub(crate) fn print_character(c: &CharacterData) {
    print!("{}", format_character(c));
}

pub(crate) fn format_character_lists(lists: &[CharacterListCategory]) -> String {
    use std::fmt::Write;
    let mut out = String::new();
    for list in lists {
        if !list.items.is_empty() {
            writeln!(out, "{}: {}", list.label, list.items.join(", ")).unwrap();
        }
    }
    out
}

pub(crate) fn format_selected_concepts(concepts: &[SelectedConcept]) -> String {
    use std::fmt::Write;
    let mut out = String::new();
    let mut last_progression: Option<&str> = None;
    for concept in concepts {
        if last_progression != Some(concept.progression.as_str()) {
            writeln!(out, "{}:", concept.progression).unwrap();
            last_progression = Some(&concept.progression);
        }
        writeln!(out, "  {}", concept.label).unwrap();
    }
    out
}

/// Dice notation and what they rolled ("1d8: 5"), or the notation alone
/// for flat damage with no dice to roll ("1").
fn dice_rolled(dice: &str, rolls: &[i64]) -> String {
    if rolls.is_empty() {
        dice.to_string()
    } else {
        format!("{dice}: {}", join_numbers(rolls))
    }
}

fn join_numbers(numbers: &[i64]) -> String {
    numbers
        .iter()
        .map(i64::to_string)
        .collect::<Vec<_>>()
        .join(", ")
}

/// What a roll modifier does, in words: "reroll dice below 2".
fn describe_modifier(m: &RollModifier) -> String {
    use ModifierValue::{Dice, Number};
    let text = match (m.kind.as_str(), &m.value) {
        ("reroll_below", Some(Number(v))) => format!("reroll dice below {v}"),
        ("minimum_die", Some(Number(v))) => format!("dice count at least {v}"),
        ("crit_range", Some(Number(v))) => format!("critical on {v}+"),
        ("bonus_dice", Some(Dice(d))) => format!("add {d}"),
        ("penalty_dice", Some(Dice(d))) => format!("subtract {d}"),
        (kind, Some(Number(v))) => format!("{kind} {v}"),
        (kind, Some(Dice(d))) => format!("{kind} {d}"),
        (kind, None) => kind.to_string(),
    };
    match &m.situation {
        Some(situation) => format!("{text} {situation} ({})", m.source.name),
        None => format!("{text} ({})", m.source.name),
    }
}

/// A dice modifier's roll, for the header: ", +1d4: 3".
fn describe_extra_dice(e: &ExtraDice) -> String {
    let sign = if e.kind == "penalty_dice" { "-" } else { "+" };
    format!(", {sign}{}: {}", e.dice, join_numbers(&e.rolls))
}

fn signed(n: i64) -> String {
    if n >= 0 {
        format!("+{n}")
    } else {
        n.to_string()
    }
}

/// Any advantage and any disadvantage cancel out to a plain roll, which
/// the applied list alone wouldn't make clear.
fn advantage_cancelled(r: &ConceptRollResult) -> bool {
    let has = |kind: &str| r.modifiers.iter().any(|m| m.kind == kind);
    r.mode == RollMode::Normal && has("advantage") && has("disadvantage")
}

/// A typed roll's parts, one line each ("5 slashing (1d8: 5)"), or none
/// when no part has a type: the header already shows untyped dice.
fn part_lines(r: &ConceptRollResult) -> Vec<String> {
    if r.parts.iter().all(|p| p.part_type.is_none()) {
        return Vec::new();
    }
    r.parts
        .iter()
        .map(|p| {
            let typed = p
                .part_type
                .as_ref()
                .map(|t| format!(" {t}"))
                .unwrap_or_default();
            if p.rolls.is_empty() {
                format!("{}{typed}", p.total)
            } else {
                format!("{}{typed} ({})", p.total, dice_rolled(&p.dice, &p.rolls))
            }
        })
        .collect()
}

/// How the dice were rolled: typed parts, the dropped roll, rerolls, a
/// critical.
fn dice_lines(r: &ConceptRollResult) -> Vec<String> {
    let mut lines = part_lines(r);
    if let Some(dropped) = &r.dropped {
        let mode = if r.mode == RollMode::Disadvantage {
            "Disadvantage"
        } else {
            "Advantage"
        };
        lines.push(format!(
            "{mode}: dropped {} (total {})",
            join_numbers(&dropped.rolls),
            dropped.total
        ));
    }
    for reroll in &r.rerolls {
        lines.push(format!("Rerolled {} -> {}", reroll.from, reroll.to));
    }
    if r.critical == Some(true) {
        lines.push("Critical!".to_string());
    }
    lines
}

/// The modifiers in effect: applied, then situational.
fn modifier_lines(r: &ConceptRollResult) -> Vec<String> {
    let mut lines = Vec::new();
    if advantage_cancelled(r) {
        lines.push("Advantage and disadvantage cancel out: one roll".to_string());
    }
    if !r.modifiers.is_empty() {
        let applied: Vec<String> = r.modifiers.iter().map(describe_modifier).collect();
        lines.push(format!("Applied: {}", applied.join("; ")));
    }
    for m in &r.situational {
        lines.push(format!(
            "Situational, not applied: {}",
            describe_modifier(m)
        ));
    }
    lines
}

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

/// A roll's result: the total and dice, then how roll modifiers changed
/// it (advantage's dropped roll, rerolls, a critical, the modifiers
/// applied) and the situational ones left to the player.
pub(crate) fn format_roll(r: &ConceptRollResult) -> String {
    let extra: String = r.extra_dice.iter().map(describe_extra_dice).collect();
    let header = format!(
        "{} ({}): {} ({}, bonus: {}{extra})",
        r.concept_name,
        r.roll_name,
        r.total,
        dice_rolled(&r.dice, &r.rolls),
        signed(r.bonus)
    );
    std::iter::once(header)
        .chain(dice_lines(r).into_iter().map(|l| format!("  {l}")))
        .chain(modifier_lines(r).into_iter().map(|l| format!("  {l}")))
        .map(|l| l + "\n")
        .collect()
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

pub(crate) fn print_characters_list(characters: &[CharacterSummary], empty_msg: &str) {
    if characters.is_empty() {
        println!("{empty_msg}");
    } else {
        for c in characters {
            println!("  - {}: {} [{}]", c.slug, c.name, c.rule_system);
        }
    }
}

pub(crate) fn print_spells(r: &PreparationStateResponse) {
    match r.preparation_mode.as_deref() {
        None | Some("") => {
            println!("No spellcasting class found for this character.");
        }
        Some("all") => {
            println!(
                "All {} spell(s) prepared (no manual preparation needed).",
                r.prepared_items.len()
            );
            if !r.always_active.is_empty() {
                println!("Always prepared: {}", r.always_active.join(", "));
            }
            if !r.prepared_items.is_empty() {
                println!("Prepared: {}", r.prepared_items.join(", "));
            }
        }
        Some("prepared") => {
            let prepared = r.prepared_items.len();
            let cap_str = r.cap.map_or_else(|| "?".to_string(), |c| c.to_string());
            println!("Prepared spells: {prepared}/{cap_str}");
            if !r.always_active.is_empty() {
                println!("Always prepared: {}", r.always_active.join(", "));
            }
            if !r.prepared_items.is_empty() {
                println!("Prepared: {}", r.prepared_items.join(", "));
            } else {
                println!("Prepared: (none)");
            }
            println!("Eligible pool: {} spell(s)", r.eligible_items.len());
        }
        Some(mode) => {
            println!("Preparation mode: {mode}");
        }
    }
}

pub(crate) fn print_pending_choices(choices: &[PendingChoice]) {
    println!("\nPending choices:");
    for c in choices {
        let roll_info = c
            .roll
            .as_deref()
            .map(|r| format!(" ({})", r))
            .unwrap_or_default();
        match c.choice_type.as_str() {
            "pending" => {
                let count = c.count.unwrap_or(1);
                let level_info = c
                    .earned_at_level
                    .map(|l| format!(" [level {}]", l))
                    .unwrap_or_default();
                println!(
                    "  • {} — {} remaining{}{}",
                    c.name, count, roll_info, level_info
                );
            }
            _ => println!("  • {}{} (available)", c.name, roll_info),
        }
    }
    println!("  Use `characters resolve_choice <slug>` to resolve.");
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

pub(crate) fn page_output(content: &str) {
    use std::io::{IsTerminal, Write};
    use std::process::{Command, Stdio};

    // Paging is for a person reading a terminal. Piped or redirected (a
    // one-shot command in a script), the output is printed as is: a pager
    // there would at best pass it through, and at worst wait for input.
    if !std::io::stdout().is_terminal() {
        print!("{content}");
        return;
    }

    let terminal_height = crossterm::terminal::size()
        .map(|(_, h)| h as usize)
        .unwrap_or(24);
    if content.lines().count() <= terminal_height {
        print!("{content}");
        return;
    }

    let pager = std::env::var("PAGER").unwrap_or_else(|_| "less".to_string());
    let mut pager_parts = pager.split_whitespace();
    let Some(program) = pager_parts.next() else {
        print!("{content}");
        return;
    };

    if let Ok(mut child) = Command::new(program)
        .args(pager_parts)
        .stdin(Stdio::piped())
        .spawn()
    {
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(content.as_bytes());
        }
        let _ = child.wait();
    } else {
        print!("{content}");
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

    fn minimal_character(name: &str) -> CharacterData {
        CharacterData {
            temp_id: None,
            slug: None,
            name: name.to_string(),
            rule_system: "test_system".to_string(),
            instance: None,
            linked_characters: vec![],
            linked_from: None,
            class_levels: vec![],
            choices: vec![],
            character_lists: vec![],
            concept_types: vec![],
            selected_concepts: vec![],
            pending_choices: vec![],
            awarded_xp: None,
            table_result: None,
        }
    }

    fn list(label: &str, items: &[&str]) -> CharacterListCategory {
        CharacterListCategory {
            label: label.to_string(),
            items: items.iter().map(|s| s.to_string()).collect(),
        }
    }

    fn wolf() -> InstanceSection {
        InstanceSection {
            concept_type_name: "Creature".to_string(),
            name: "Wolf".to_string(),
            details: vec![InstanceDetail {
                label: "Size".to_string(),
                value: "Medium".to_string(),
            }],
            sections: vec![InstanceEntries {
                label: "Actions".to_string(),
                items: vec![
                    NamedEntry {
                        name: "Bite".to_string(),
                        description: "Melee Weapon Attack: +4 to hit.".to_string(),
                    },
                    NamedEntry {
                        name: "Multiattack".to_string(),
                        description: String::new(),
                    },
                ],
            }],
        }
    }

    #[test]
    fn an_instantiated_character_shows_its_concept_details_and_sections() {
        let mut c = minimal_character("Grey Fang");
        c.instance = Some(wolf());
        let out = format_character(&c);

        assert!(out.contains("System: test_system\nCreature: Wolf\n  Size: Medium\n"));
        assert!(
            out.contains("\nActions:\n  Bite. Melee Weapon Attack: +4 to hit.\n  Multiattack\n")
        );
    }

    #[test]
    fn a_sheet_lists_links_naming_the_concept_of_a_renamed_one() {
        let link = |label: &str, name: &str, concept: Option<&str>| LinkedCharacterEntry {
            label: label.to_string(),
            name: name.to_string(),
            instance_of: concept.map(str::to_string),
        };
        let mut c = minimal_character("Elora");
        c.linked_characters = vec![
            link("familiar", "Biscuit", Some("Mastiff")),
            link("wild_shape", "Wolf", Some("Wolf")),
            link("ward", "Pip", None),
        ];
        let out = format_character(&c);
        assert!(out.contains(
            "Linked characters:\n  familiar: Biscuit (Mastiff)\n  wild_shape: Wolf\n  ward: Pip\n"
        ));
    }

    #[test]
    fn a_linked_characters_sheet_says_whose_it_is() {
        let mut c = minimal_character("Wolf");
        c.linked_from = Some(LinkedFrom {
            character: "elora".to_string(),
            name: "Elora".to_string(),
            label: "wild_shape".to_string(),
        });
        assert!(
            format_character(&c).contains("── Wolf ──\nLinked to Elora (elora) as wild_shape\n")
        );
    }

    #[test]
    fn a_character_built_the_usual_way_has_no_instance_lines() {
        let out = format_character(&minimal_character("Thorin"));
        assert!(!out.contains("Creature"));
    }

    #[test]
    fn format_character_lists_empty_returns_empty_string() {
        assert_eq!(format_character_lists(&[]), "");
    }

    #[test]
    fn format_character_lists_single_entry() {
        let out = format_character_lists(&[list("Skills", &["Acrobatics", "Stealth"])]);
        assert!(out.contains("Skills: Acrobatics, Stealth"));
        assert!(!out.contains("Languages"));
    }

    #[test]
    fn format_character_lists_multiple_entries() {
        let out = format_character_lists(&[
            list("Skills", &["Stealth"]),
            list("Languages", &["Common", "Elvish"]),
        ]);
        assert!(out.contains("Skills: Stealth"));
        assert!(out.contains("Languages: Common, Elvish"));
        assert!(!out.contains("Weapons"));
    }

    #[test]
    fn format_character_lists_damage_resistances() {
        let out = format_character_lists(&[list("Damage Resistances", &["Poison", "Fire"])]);
        assert!(out.contains("Damage Resistances: Poison, Fire"));
        assert!(!out.contains("Languages"));
    }

    #[test]
    fn format_character_without_slug() {
        let out = format_character(&minimal_character("Aria"));
        assert!(out.contains("── Aria ──"));
        assert!(out.contains("System: test_system"));
    }

    #[test]
    fn format_character_shows_class_levels() {
        let level = |name: &str, level| ClassLevelEntry {
            id: name.to_lowercase(),
            name: name.to_string(),
            level,
        };
        let c = CharacterData {
            class_levels: vec![level("Wizard", 2), level("Rogue", 1)],
            ..minimal_character("Aria")
        };
        assert!(format_character(&c).contains("Levels: Wizard 2 / Rogue 1"));
    }

    #[test]
    fn format_character_omits_levels_without_class_levels() {
        assert!(!format_character(&minimal_character("Aria")).contains("Levels:"));
    }

    #[test]
    fn format_character_with_slug() {
        let c = CharacterData {
            slug: Some("aria-1".to_string()),
            ..minimal_character("Aria")
        };
        assert!(format_character(&c).contains("── Aria (aria-1) ──"));
    }

    #[test]
    fn format_character_includes_choices() {
        let c = CharacterData {
            choices: vec![ChoiceEntry {
                type_name: "Race".to_string(),
                value: "Elf".to_string(),
                attributed: false,
            }],
            ..minimal_character("Aria")
        };
        let out = format_character(&c);
        assert!(out.contains("Race: Elf\n"));
        assert!(!out.contains("identity only"));
    }

    #[test]
    fn format_character_marks_attributed_choices_identity_only() {
        let c = CharacterData {
            choices: vec![ChoiceEntry {
                type_name: "Race".to_string(),
                value: "Elf".to_string(),
                attributed: true,
            }],
            ..minimal_character("Drow")
        };
        assert!(format_character(&c).contains("Race: Elf (identity only)\n"));
    }

    #[test]
    fn format_character_includes_concept_types_and_fields() {
        let c = CharacterData {
            concept_types: vec![ConceptTypeValues {
                name: "Ability".to_string(),
                concepts: vec![ConceptValues {
                    name: "Strength".to_string(),
                    fields: vec![FieldValue {
                        name: "score".to_string(),
                        value: "16".to_string(),
                    }],
                }],
            }],
            ..minimal_character("Aria")
        };
        let out = format_character(&c);
        assert!(out.contains("Strength"));
        assert!(out.contains("score: 16"));
    }

    fn selected(progression: &str, id: &str, label: &str) -> SelectedConcept {
        SelectedConcept {
            progression: progression.to_string(),
            id: id.to_string(),
            label: label.to_string(),
        }
    }

    #[test]
    fn format_selected_concepts_empty() {
        assert_eq!(format_selected_concepts(&[]), "");
    }

    #[test]
    fn format_selected_concepts_groups_by_progression() {
        let concepts = vec![
            selected(
                "Spells Known",
                "fire_bolt",
                "Fire Bolt: Level 0, evocation (VS)",
            ),
            selected(
                "Spells Known",
                "magic_missile",
                "Magic Missile: Level 1, evocation (S)",
            ),
        ];
        let out = format_selected_concepts(&concepts);
        assert!(out.contains("Spells Known:"));
        assert!(out.contains("  Fire Bolt: Level 0, evocation (VS)"));
        assert!(out.contains("  Magic Missile: Level 1, evocation (S)"));
    }

    #[test]
    fn format_selected_concepts_multiple_progressions() {
        let concepts = vec![
            selected("Spells Known", "fire_bolt", "Fire Bolt"),
            selected("Blessings", "second_wind", "Second Wind"),
        ];
        let out = format_selected_concepts(&concepts);
        assert!(out.contains("Spells Known:"));
        assert!(out.contains("  Fire Bolt"));
        assert!(out.contains("Blessings:"));
        assert!(out.contains("  Second Wind"));
    }

    #[test]
    fn format_character_includes_character_lists() {
        let c = CharacterData {
            character_lists: vec![list("Skills", &["Stealth"]), list("Languages", &["Common"])],
            ..minimal_character("Aria")
        };
        let out = format_character(&c);
        assert!(out.contains("Skills: Stealth"));
        assert!(out.contains("Languages: Common"));
    }

    fn roll_result() -> ConceptRollResult {
        ConceptRollResult {
            concept_name: "Wisdom".to_string(),
            roll_name: "Saving Throw".to_string(),
            dice: "1d20".to_string(),
            rolls: vec![14],
            parts: vec![],
            bonus: 2,
            total: 16,
            mode: RollMode::Normal,
            dropped: None,
            rerolls: vec![],
            critical: None,
            modifiers: vec![],
            situational: vec![],
            extra_dice: vec![],
        }
    }

    fn modifier(
        kind: &str,
        value: Option<i64>,
        situation: Option<&str>,
        source: &str,
    ) -> RollModifier {
        RollModifier {
            kind: kind.to_string(),
            value: value.map(ModifierValue::Number),
            situation: situation.map(str::to_string),
            source: ModifierSource {
                name: source.to_string(),
            },
        }
    }

    #[test]
    fn format_roll_plain() {
        let mut r = roll_result();
        r.bonus = -1;
        r.total = 13;
        assert_eq!(
            format_roll(&r),
            "Wisdom (Saving Throw): 13 (1d20: 14, bonus: -1)\n"
        );
    }

    #[test]
    fn format_roll_shows_the_dropped_roll_rerolls_and_a_critical() {
        let mut r = roll_result();
        r.mode = RollMode::Disadvantage;
        r.dropped = Some(DroppedRoll {
            rolls: vec![19],
            total: 21,
        });
        r.rerolls = vec![Reroll { from: 1, to: 14 }];
        r.critical = Some(true);
        r.modifiers = vec![
            modifier("disadvantage", None, None, "Chain Mail"),
            modifier("reroll_below", Some(2), None, "Halfling"),
        ];
        let out = format_roll(&r);
        assert!(out.contains("  Disadvantage: dropped 19 (total 21)\n"));
        assert!(out.contains("  Rerolled 1 -> 14\n"));
        assert!(out.contains("  Critical!\n"));
        assert!(
            out.contains("  Applied: disadvantage (Chain Mail); reroll dice below 2 (Halfling)\n")
        );
    }

    #[test]
    fn format_roll_lists_typed_parts_with_their_damage_type() {
        let mut r = roll_result();
        r.concept_name = "Flame Tongue".to_string();
        r.roll_name = "Weapon Damage".to_string();
        r.dice = "1d8+2d6".to_string();
        r.rolls = vec![5, 3, 4];
        r.parts = vec![
            RollPart {
                dice: "1d8".to_string(),
                part_type: Some("slashing".to_string()),
                rolls: vec![5],
                total: 5,
            },
            RollPart {
                dice: "2d6".to_string(),
                part_type: Some("fire".to_string()),
                rolls: vec![3, 4],
                total: 7,
            },
        ];
        r.total = 14;
        assert_eq!(
            format_roll(&r),
            "Flame Tongue (Weapon Damage): 14 (1d8+2d6: 5, 3, 4, bonus: +2)\n  \
             5 slashing (1d8: 5)\n  7 fire (2d6: 3, 4)\n"
        );
    }

    #[test]
    fn format_roll_shows_flat_damage_without_rolls() {
        let mut r = roll_result();
        r.concept_name = "Blowgun".to_string();
        r.roll_name = "Weapon Damage".to_string();
        r.dice = "1".to_string();
        r.rolls = vec![];
        r.parts = vec![RollPart {
            dice: "1".to_string(),
            part_type: Some("piercing".to_string()),
            rolls: vec![],
            total: 1,
        }];
        r.total = 3;
        assert_eq!(
            format_roll(&r),
            "Blowgun (Weapon Damage): 3 (1, bonus: +2)\n  1 piercing\n"
        );
    }

    #[test]
    fn format_roll_leaves_out_untyped_parts() {
        let mut r = roll_result();
        r.parts = vec![RollPart {
            dice: "1d20".to_string(),
            part_type: None,
            rolls: vec![14],
            total: 14,
        }];
        assert_eq!(
            format_roll(&r),
            "Wisdom (Saving Throw): 16 (1d20: 14, bonus: +2)\n"
        );
    }

    #[test]
    fn format_roll_shows_no_critical_when_there_is_none() {
        let mut r = roll_result();
        r.critical = Some(false);
        assert!(!format_roll(&r).contains("Critical"));
    }

    #[test]
    fn format_roll_describes_each_kind() {
        let mut r = roll_result();
        r.modifiers = vec![
            modifier("minimum_die", Some(10), None, "Rogue"),
            modifier("crit_range", Some(19), None, "Champion"),
            modifier("advantage", None, None, "Bless"),
        ];
        assert!(format_roll(&r).contains(
            "Applied: dice count at least 10 (Rogue); critical on 19+ (Champion); advantage (Bless)"
        ));
    }

    #[test]
    fn format_roll_adds_extra_dice_to_the_header_and_describes_dice_kinds() {
        let mut r = roll_result();
        r.total = 15;
        let extra = |kind: &str, rolls: Vec<i64>| ExtraDice {
            kind: kind.to_string(),
            dice: "1d4".to_string(),
            rolls,
        };
        r.extra_dice = vec![extra("bonus_dice", vec![3]), extra("penalty_dice", vec![4])];
        let dice = |kind: &str, source: &str| RollModifier {
            value: Some(ModifierValue::Dice("1d4".to_string())),
            ..modifier(kind, None, None, source)
        };
        r.modifiers = vec![dice("bonus_dice", "Blessed"), dice("penalty_dice", "Bane")];
        let out = format_roll(&r);
        assert!(
            out.starts_with("Wisdom (Saving Throw): 15 (1d20: 14, bonus: +2, +1d4: 3, -1d4: 4)\n")
        );
        assert!(out.contains("  Applied: add 1d4 (Blessed); subtract 1d4 (Bane)\n"));
    }

    #[test]
    fn format_roll_says_when_advantage_and_disadvantage_cancel() {
        let mut r = roll_result();
        r.modifiers = vec![
            modifier("advantage", None, None, "Barbarian"),
            modifier("disadvantage", None, None, "Chain Mail"),
        ];
        assert!(format_roll(&r).contains("  Advantage and disadvantage cancel out: one roll\n"));
    }

    #[test]
    fn format_roll_lists_situational_modifiers_as_not_applied() {
        let mut r = roll_result();
        r.situational = vec![modifier("advantage", None, Some("against poison"), "Dwarf")];
        assert!(
            format_roll(&r)
                .contains("  Situational, not applied: advantage against poison (Dwarf)\n")
        );
        assert!(!format_roll(&r).contains("Applied:"));
    }
}
