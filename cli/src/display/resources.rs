//! Table play: a character's resources and resource actions.

use std::fmt::Write;

use crate::protocol::{ActionEntry, ResourceEntry};

/// "Hit Points: 7/12 (+3 temporary)"; the temporary pool only while it
/// holds something.
fn resource_line(r: &ResourceEntry) -> String {
    match r.temporary {
        Some(t) if t > 0 => format!("{}: {}/{} (+{t} temporary)", r.name, r.current, r.max),
        _ => format!("{}: {}/{}", r.name, r.current, r.max),
    }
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
/// can't perform it now.
fn action_line(a: &ActionEntry) -> String {
    let mut line = a.name.clone();
    if let Some(events) = &a.during {
        let names: Vec<&str> = events.iter().map(|e| e.name.as_str()).collect();
        write!(line, ", during {}", names.join(" or ")).unwrap();
    }
    if !a.available {
        line.push_str(" (not available now)");
    }
    line
}

/// "\nActions:" and a line per action, or nothing for none.
pub(crate) fn format_actions(actions: &[ActionEntry]) -> String {
    section("Actions", actions.iter().map(action_line))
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
            max,
            temporary,
        }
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
            },
            ActionEntry {
                id: "spend_hit_die_d10".to_string(),
                name: "Spend a Hit Die (d10)".to_string(),
                available: true,
                during: Some(vec![short_rest]),
            },
        ]);
        assert_eq!(
            out,
            "\nActions:\n  Death Saving Throw (not available now)\n  Spend a Hit Die (d10), during Short Rest\n"
        );
    }
}
