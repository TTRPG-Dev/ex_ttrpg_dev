//! Table play: a character's resources and resource actions.

use std::fmt::Write;

use super::applied::{durations_text, lasts_until_removed};
use crate::protocol::{
    ActionEntry, ActionResult, AppliedChange, ResourceChange, ResourceEntry, TableChanges,
};

/// A max as shown: "?" when the system's max isn't a whole number.
fn max_text(max: Option<i64>) -> String {
    max.map_or_else(|| "?".to_string(), |m| m.to_string())
}

/// "Hit Points: 7/12 (+3 temporary)"; the temporary pool only while it
/// holds something. A max that isn't a whole number reads "?", with why.
/// An unlimited resource reads "Rages: unlimited".
fn resource_line(r: &ResourceEntry) -> String {
    if r.unlimited {
        return format!("{}: unlimited", r.name);
    }
    let mut line = format!("{}: {}/{}", r.name, r.current, max_text(r.max));
    match r.temporary {
        Some(t) if t > 0 => write!(line, " (+{t} temporary)").unwrap(),
        _ => {}
    }
    if r.max.is_none() {
        line.push_str(" (the system's max isn't a whole number)");
    }
    line
}

/// "\n{title}:" and each line indented, or nothing for no lines.
fn section(title: &str, lines: impl Iterator<Item = String>) -> String {
    let body: String = lines.map(|line| format!("  {line}\n")).collect();
    if body.is_empty() {
        body
    } else {
        format!("\n{title}:\n{body}")
    }
}

/// "\nResources:" and a line per resource, or nothing for none.
pub(crate) fn format_resources(resources: &[ResourceEntry]) -> String {
    section("Resources", resources.iter().map(resource_line))
}

/// "Spend a Hit Die (d10), during Short Rest", marked when the character
/// can't perform it now, with why when the system's condition for it is
/// broken.
fn action_line(a: &ActionEntry) -> String {
    let mut line = a.name.clone();
    if let Some(events) = &a.during {
        let names: Vec<&str> = events.iter().map(|e| e.name.as_str()).collect();
        write!(line, ", during {}", names.join(" or ")).unwrap();
    }
    match &a.error {
        Some(error) => write!(line, " (unavailable: {error})").unwrap(),
        None if !a.available => line.push_str(" (not available now)"),
        None => {}
    }
    line
}

/// "\nActions:" and a line per action, or nothing for none.
pub(crate) fn format_actions(actions: &[ActionEntry]) -> String {
    section("Actions", actions.iter().map(action_line))
}

/// "Hit Points: 12 → 7; temporary 3 → 0": each of current, temporary pool
/// and max that changed. A current or temporary value the resource didn't
/// have before (a resource new to the system) reads as 0; a max it didn't
/// have, or that isn't a whole number, as "?". An unlimited resource shows
/// its uses in place of its current value ("Relentless Rage: used 0 → 1"),
/// as the sheet shows "unlimited" in place of its count, and a change to
/// whether it's unlimited says so.
fn resource_change_line(r: &ResourceChange) -> String {
    let mut parts = Vec::new();
    let before = |value: Option<i64>| value.unwrap_or(0);
    match (r.unlimited_before, r.unlimited) {
        (false, true) => parts.push("now unlimited".to_string()),
        (true, false) => parts.push("no longer unlimited".to_string()),
        _ => {}
    }
    if r.unlimited {
        if r.used_before != r.used {
            parts.push(format!(
                "used {} → {}",
                before(r.used_before),
                before(r.used)
            ));
        }
    } else if r.current_before != Some(r.current) {
        parts.push(format!("{} → {}", before(r.current_before), r.current));
    }
    if r.temporary_before != r.temporary {
        let now = r.temporary.unwrap_or(0);
        parts.push(format!("temporary {} → {now}", before(r.temporary_before)));
    }
    if r.max_before != r.max {
        parts.push(format!(
            "max {} → {}",
            max_text(r.max_before),
            max_text(r.max)
        ));
    }
    format!("{}: {}", r.name, parts.join("; "))
}

/// "Unconscious applied", "Poisoned applied: 1 hour left", "Poisoned
/// ended", "Exhaustion level 2 → 1", "Frightened: 5 rounds left". How long
/// it lasts is left out for a concept that lasts until removed, which is
/// most conditions: saying so on every change would be noise. The
/// exception is a change to its durations alone, where that's the news.
fn applied_change_line(a: &AppliedChange) -> String {
    let level = |level: Option<i64>| level.map(|l| format!(" (level {l})")).unwrap_or_default();
    let lasts = if lasts_until_removed(&a.durations) {
        String::new()
    } else {
        format!(": {}", durations_text(&a.durations))
    };
    match (a.applied_before, a.applied) {
        (false, true) => format!("{} applied{}{lasts}", a.name, level(a.level)),
        (true, false) => format!("{} ended", a.name),
        _ if a.level_before != a.level => format!(
            "{} level {} → {}",
            a.name,
            a.level_before.unwrap_or(0),
            a.level.unwrap_or(0)
        ),
        _ if lasts.is_empty() => format!("{}: now lasts until removed", a.name),
        _ => format!("{}{lasts}", a.name),
    }
}

/// A line per resource and applied concept that changed, then what a
/// clamped spend left over, or "No change." for none of them.
pub(crate) fn format_changes(changes: &TableChanges, overflow: Option<i64>) -> String {
    let mut out = String::new();
    for r in &changes.resources {
        writeln!(out, "{}", resource_change_line(r)).unwrap();
    }
    for a in &changes.applied {
        writeln!(out, "{}", applied_change_line(a)).unwrap();
    }
    if let Some(left) = overflow.filter(|n| *n > 0) {
        writeln!(out, "{left} left over past 0").unwrap();
    }
    if out.is_empty() {
        out.push_str("No change.\n");
    }
    out
}

/// "Rolled 7, total 9." (just "Rolled 7." when they're the same).
fn rolled_line(roll: i64, total: i64) -> String {
    if roll == total {
        format!("Rolled {roll}.\n")
    } else {
        format!("Rolled {roll}, total {total}.\n")
    }
}

/// What performing an action rolled, before what it changed. A made roll
/// (a death save as a saving throw) is shown as `characters roll` shows
/// it; an exchange without dice shows nothing.
pub(crate) fn format_action_result(result: &ActionResult) -> String {
    match result {
        ActionResult::Exchange {
            rolled: Some(rolled),
            restored: Some(restored),
        } => rolled_line(*rolled, *restored),
        ActionResult::Exchange { .. } => String::new(),
        ActionResult::Rolled {
            roll,
            total,
            outcome,
            roll_result,
        } => {
            let mut out = match roll_result {
                Some(made) => super::format_roll(made),
                None => rolled_line(*roll, *total),
            };
            if outcome.is_none() {
                out.push_str("No outcome matched.\n");
            }
            out
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::EventRef;

    fn resource(name: &str, current: i64, max: i64, temporary: Option<i64>) -> ResourceEntry {
        ResourceEntry {
            id: name.to_lowercase(),
            name: name.to_string(),
            current,
            max: Some(max),
            temporary,
            unlimited: false,
        }
    }

    #[test]
    fn an_unlimited_resource_shows_unlimited_in_place_of_its_count() {
        let rages = ResourceEntry {
            unlimited: true,
            ..resource("Rages", 4, 6, None)
        };
        assert_eq!(
            format_resources(&[rages]),
            "\nResources:\n  Rages: unlimited\n"
        );
    }

    #[test]
    fn resources_show_current_of_max_and_a_temporary_pool_that_holds_something() {
        let out = format_resources(&[
            resource("Hit Dice (d10)", 1, 1, None),
            resource("Hit Points", 7, 12, Some(3)),
            resource("Ki", 2, 5, Some(0)),
        ]);
        assert_eq!(
            out,
            "\nResources:\n  Hit Dice (d10): 1/1\n  Hit Points: 7/12 (+3 temporary)\n  Ki: 2/5\n"
        );
    }

    #[test]
    fn a_max_that_is_not_a_whole_number_reads_as_unknown() {
        let broken = ResourceEntry {
            max: None,
            ..resource("Hit Dice (d10)", 0, 0, None)
        };
        assert_eq!(
            resource_line(&broken),
            "Hit Dice (d10): 0/? (the system's max isn't a whole number)"
        );
        let change = ResourceChange {
            max: None,
            ..hit_points((12, 12), (0, 0))
        };
        assert_eq!(resource_change_line(&change), "Hit Points: max 12 → ?");
    }

    #[test]
    fn an_unlimited_resource_change_shows_its_uses() {
        let relentless = ResourceChange {
            name: "Relentless Rage".to_string(),
            unlimited_before: true,
            unlimited: true,
            used_before: Some(0),
            used: Some(1),
            max_before: Some(0),
            max: Some(0),
            ..hit_points((0, 0), (0, 0))
        };
        assert_eq!(
            resource_change_line(&relentless),
            "Relentless Rage: used 0 → 1"
        );

        let reached_20th = ResourceChange {
            name: "Rages".to_string(),
            unlimited: true,
            used_before: Some(2),
            used: Some(2),
            max_before: Some(6),
            max: Some(6),
            ..hit_points((4, 4), (0, 0))
        };
        assert_eq!(resource_change_line(&reached_20th), "Rages: now unlimited");
    }

    #[test]
    fn no_resources_is_no_section() {
        assert_eq!(format_resources(&[]), "");
        assert_eq!(format_actions(&[]), "");
    }

    #[test]
    fn actions_name_their_events_and_mark_what_is_unavailable() {
        let short_rest = EventRef {
            id: "short_rest".to_string(),
            name: "Short Rest".to_string(),
        };
        let out = format_actions(&[
            ActionEntry {
                id: "death_save".to_string(),
                name: "Death Saving Throw".to_string(),
                available: false,
                during: None,
                error: None,
            },
            ActionEntry {
                id: "spend_hit_die_d10".to_string(),
                name: "Spend a Hit Die (d10)".to_string(),
                available: true,
                during: Some(vec![short_rest]),
                error: None,
            },
            ActionEntry {
                id: "rage".to_string(),
                name: "Rage".to_string(),
                available: false,
                during: None,
                error: Some("the system's condition for rage didn't evaluate".to_string()),
            },
        ]);
        assert_eq!(
            out,
            "\nActions:\n  Death Saving Throw (not available now)\n  Spend a Hit Die (d10), during Short Rest\n  Rage (unavailable: the system's condition for rage didn't evaluate)\n"
        );
    }

    fn hit_points(current: (i64, i64), temporary: (i64, i64)) -> ResourceChange {
        ResourceChange {
            name: "Hit Points".to_string(),
            current_before: Some(current.0),
            current: current.1,
            temporary_before: Some(temporary.0),
            temporary: Some(temporary.1),
            max_before: Some(12),
            max: Some(12),
            unlimited_before: false,
            unlimited: false,
            used_before: None,
            used: None,
        }
    }

    fn applied(name: &str, before: (bool, Option<i64>), now: (bool, Option<i64>)) -> AppliedChange {
        AppliedChange {
            name: name.to_string(),
            applied_before: before.0,
            applied: now.0,
            level_before: before.1,
            level: now.1,
            durations: vec![],
        }
    }

    #[test]
    fn changes_show_what_moved_and_what_a_hook_did() {
        let changes = TableChanges {
            resources: vec![hit_points((7, 0), (3, 0))],
            applied: vec![applied("Unconscious", (false, None), (true, None))],
        };
        assert_eq!(
            format_changes(&changes, Some(8)),
            "Hit Points: 7 → 0; temporary 3 → 0\nUnconscious applied\n8 left over past 0\n"
        );
    }

    #[test]
    fn a_change_to_the_temporary_pool_or_max_alone_shows_only_that() {
        let temp_only = hit_points((12, 12), (0, 5));
        let lower_max = ResourceChange {
            max: Some(6),
            current: 6,
            ..hit_points((12, 6), (0, 0))
        };
        assert_eq!(
            resource_change_line(&temp_only),
            "Hit Points: temporary 0 → 5"
        );
        assert_eq!(
            resource_change_line(&lower_max),
            "Hit Points: 12 → 6; max 12 → 6"
        );
    }

    #[test]
    fn applied_concepts_show_applied_ended_and_level_changes() {
        let cases = [
            (
                applied("Exhaustion", (false, None), (true, Some(1))),
                "Exhaustion applied (level 1)",
            ),
            (
                applied("Poisoned", (true, None), (false, None)),
                "Poisoned ended",
            ),
            (
                applied("Exhaustion", (true, Some(2)), (true, Some(1))),
                "Exhaustion level 2 → 1",
            ),
        ];
        for (change, line) in cases {
            assert_eq!(applied_change_line(&change), line);
        }
    }

    #[test]
    fn a_duration_change_shows_what_is_left() {
        let durations = vec![crate::protocol::DurationEntry {
            ends_on: vec![],
            time_left: Some(crate::protocol::TimeLeftEntry {
                amount: 5,
                unit_name: "Round".to_string(),
            }),
        }];
        let passed = AppliedChange {
            durations: durations.clone(),
            ..applied("Frightened", (true, None), (true, None))
        };
        let new = AppliedChange {
            durations,
            ..applied("Poisoned", (false, None), (true, None))
        };
        assert_eq!(applied_change_line(&passed), "Frightened: 5 rounds left");
        assert_eq!(applied_change_line(&new), "Poisoned applied: 5 rounds left");
    }

    #[test]
    fn a_duration_change_to_until_removed_says_so() {
        // Its timed duration was swapped for, or outlasted by, one that
        // never ends: still applied, same level, nothing left to count.
        let now_indefinite = applied("Poisoned", (true, None), (true, None));
        assert_eq!(
            applied_change_line(&now_indefinite),
            "Poisoned: now lasts until removed"
        );
    }

    #[test]
    fn nothing_changed_says_so_and_zero_overflow_is_not_shown() {
        assert_eq!(
            format_changes(&TableChanges::default(), Some(0)),
            "No change.\n"
        );
    }

    #[test]
    fn an_action_result_shows_its_roll() {
        let exchange = ActionResult::Exchange {
            rolled: Some(7),
            restored: Some(9),
        };
        let no_dice = ActionResult::Exchange {
            rolled: None,
            restored: None,
        };
        let unmatched = ActionResult::Rolled {
            roll: 4,
            total: 4,
            outcome: None,
            roll_result: None,
        };
        assert_eq!(format_action_result(&exchange), "Rolled 7, total 9.\n");
        assert_eq!(format_action_result(&no_dice), "");
        assert_eq!(
            format_action_result(&unmatched),
            "Rolled 4.\nNo outcome matched.\n"
        );
    }
}
