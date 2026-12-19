//! A roll's result: its total and dice, and how roll modifiers changed it.

use crate::protocol::{ConceptRollResult, ExtraDice, ModifierValue, RollMode, RollModifier};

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

/// A roll's result: the total and dice, then how roll modifiers changed
/// it (advantage's dropped roll, rerolls, a critical, the modifiers
/// applied) and the situational ones left to the player.
pub(crate) fn format_roll(r: &ConceptRollResult) -> String {
    let extra: String = r.extra_dice.iter().map(describe_extra_dice).collect();
    let source = r
        .source
        .as_ref()
        .map(|s| format!(", as {}", s.name))
        .unwrap_or_default();
    let header = format!(
        "{} ({}{source}): {} ({}, bonus: {}{extra})",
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::*;

    fn roll_result() -> ConceptRollResult {
        ConceptRollResult {
            concept_name: "Wisdom".to_string(),
            roll_name: "Saving Throw".to_string(),
            source: None,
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
    fn format_roll_names_a_spell_attacks_source() {
        let mut r = roll_result();
        r.concept_name = "Charm Person".to_string();
        r.roll_name = "Spell Attack".to_string();
        r.source = Some(RollSource {
            name: "Bard".to_string(),
        });
        assert_eq!(
            format_roll(&r),
            "Charm Person (Spell Attack, as Bard): 16 (1d20: 14, bonus: +2)\n"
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
