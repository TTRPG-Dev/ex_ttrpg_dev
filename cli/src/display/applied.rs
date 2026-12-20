//! Table play: the concepts applied to a character (conditions) and how
//! long each lasts.

use crate::protocol::{AppliedEntry, CountdownEntry, DurationEntry, TimeLeftEntry};

/// "10 minutes left", "1 round left".
fn time_left_text(t: &TimeLeftEntry) -> String {
    let unit = t.unit_name.to_lowercase();
    let plural = if t.amount == 1 { "" } else { "s" };
    format!("{} {unit}{plural} left", t.amount)
}

/// "until End of Turn", or "until End of Turn ×3" when it takes more than
/// one.
fn countdown_text(c: &CountdownEntry) -> String {
    if c.remaining == 1 {
        format!("until {}", c.name)
    } else {
        format!("until {} ×{}", c.name, c.remaining)
    }
}

/// One duration: whichever of its time and countdowns comes first, joined
/// with "or", or "until removed" for one that never ends.
fn duration_text(d: &DurationEntry) -> String {
    let parts: Vec<String> = d
        .time_left
        .iter()
        .map(time_left_text)
        .chain(d.ends_on.iter().map(countdown_text))
        .collect();
    if parts.is_empty() {
        "until removed".to_string()
    } else {
        parts.join(" or ")
    }
}

/// Every running duration, joined with "; " (the concept lasts until the
/// last of them ends).
pub(crate) fn durations_text(durations: &[DurationEntry]) -> String {
    let texts: Vec<String> = durations.iter().map(duration_text).collect();
    texts.join("; ")
}

/// Whether none of `durations` ever ends on its own.
pub(crate) fn lasts_until_removed(durations: &[DurationEntry]) -> bool {
    durations
        .iter()
        .all(|d| d.time_left.is_none() && d.ends_on.is_empty())
}

/// "Exhaustion (level 2): until removed", or "Dazed: no longer in the
/// system" for an entry the system doesn't declare any more.
fn applied_line(a: &AppliedEntry) -> String {
    if a.inactive {
        return format!(
            "{}: no longer in the system (it has no effect; remove it)",
            a.name
        );
    }
    let level = a.level.map(|l| format!(" (level {l})")).unwrap_or_default();
    format!("{}{level}: {}", a.name, durations_text(&a.durations))
}

/// The concept types' names, in the order they first appear.
fn type_names(applied: &[AppliedEntry]) -> Vec<&str> {
    let mut types: Vec<&str> = applied.iter().map(|a| a.type_name.as_str()).collect();
    let mut seen = std::collections::HashSet::new();
    types.retain(|t| seen.insert(*t));
    types
}

/// A section per concept type ("\nConditions:"), in the order the types
/// first appear, with a line per applied concept; nothing for none.
pub(crate) fn format_applied(applied: &[AppliedEntry]) -> String {
    type_names(applied)
        .into_iter()
        .map(|type_name| {
            let lines: String = applied
                .iter()
                .filter(|a| a.type_name == type_name)
                .map(|a| format!("  {}\n", applied_line(a)))
                .collect();
            format!("\n{type_name}s:\n{lines}")
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn time(amount: i64, unit: &str) -> Option<TimeLeftEntry> {
        Some(TimeLeftEntry {
            amount,
            unit_name: unit.to_string(),
        })
    }

    fn countdown(name: &str, remaining: i64) -> CountdownEntry {
        CountdownEntry {
            name: name.to_string(),
            remaining,
        }
    }

    fn applied(name: &str, level: Option<i64>, durations: Vec<DurationEntry>) -> AppliedEntry {
        AppliedEntry {
            name: name.to_string(),
            type_name: "Condition".to_string(),
            level,
            durations,
            inactive: false,
        }
    }

    #[test]
    fn a_duration_reads_as_whichever_ends_first() {
        let frightened = DurationEntry {
            ends_on: vec![countdown("End of Turn", 3)],
            time_left: time(1, "Minute"),
        };
        let cursed = DurationEntry {
            ends_on: vec![countdown("Long Rest", 1)],
            time_left: None,
        };
        let indefinite = DurationEntry {
            ends_on: vec![],
            time_left: None,
        };
        assert_eq!(
            duration_text(&frightened),
            "1 minute left or until End of Turn ×3"
        );
        assert_eq!(duration_text(&cursed), "until Long Rest");
        assert_eq!(duration_text(&indefinite), "until removed");
    }

    #[test]
    fn an_inactive_entry_says_it_is_no_longer_in_the_system() {
        let dazed = AppliedEntry {
            inactive: true,
            ..applied("dazed", None, vec![])
        };
        assert_eq!(
            applied_line(&dazed),
            "dazed: no longer in the system (it has no effect; remove it)"
        );
    }

    #[test]
    fn applied_concepts_are_grouped_by_type_with_levels_and_durations() {
        let poisoned = DurationEntry {
            ends_on: vec![],
            time_left: time(10, "Minute"),
        };
        let again = DurationEntry {
            ends_on: vec![],
            time_left: time(1, "Hour"),
        };
        let forever = DurationEntry {
            ends_on: vec![],
            time_left: None,
        };
        let out = format_applied(&[
            applied("Poisoned", None, vec![poisoned, again]),
            applied("Exhaustion", Some(2), vec![forever]),
        ]);
        assert_eq!(
            out,
            "\nConditions:\n  Poisoned: 10 minutes left; 1 hour left\n  Exhaustion (level 2): until removed\n"
        );
        assert_eq!(format_applied(&[]), "");
    }
}
