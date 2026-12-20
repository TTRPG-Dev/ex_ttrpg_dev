//! Table play: `characters resources` (listing, spend, restore, temp),
//! `characters event` and `characters perform`.

use super::{CmdResult, Failed, call_or_report, fail};
use crate::display;
use crate::engine::Engine;
use crate::prompts::{can_prompt, prompt_integer, prompt_yes_no};
use crate::protocol::{ActionEntry, ChangeResponse, EventRef, Request, ResourcesResponse};

/// `characters resources ...`, with the tokens after `resources`.
pub(crate) fn handle_resources(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    match tokens {
        ["spend", slug, resource, amount, flags @ ..] => {
            let clamp = match flags {
                [] => None,
                ["--clamp"] => Some(true),
                _ => {
                    return Err(fail(
                        "Expected `characters resources spend <slug> <resource> <amount> [--clamp]`.",
                    ));
                }
            };
            let req = Request::CharactersResourcesSpend {
                character: slug,
                resource,
                amount: parse_amount(amount)?,
                clamp,
            };
            change(&req, engine)
        }
        ["restore", slug, resource, amount] => change(
            &Request::CharactersResourcesRestore {
                character: slug,
                resource,
                amount: parse_amount(amount)?,
            },
            engine,
        ),
        ["temp", slug, resource, amount] => change(
            &Request::CharactersResourcesTemp {
                character: slug,
                resource,
                amount: parse_amount(amount)?,
            },
            engine,
        ),
        [slug] => list(&Request::CharactersResources { character: slug }, engine),
        _ => Err(fail(
            "Expected a character. Try `characters resources --help`.",
        )),
    }
}

/// `characters event <slug> <event>`, with the tokens after `event`.
/// Then, at a terminal, offers the actions limited to the event (spending
/// Hit Dice on a short rest) one at a time, until the player stops or
/// none is available.
pub(crate) fn handle_event(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    let [slug, event] = tokens else {
        return Err(fail("Expected `characters event <slug> <event>`."));
    };
    let req = Request::CharactersEvent {
        character: slug,
        event,
    };
    let r = call_or_report::<ChangeResponse>(engine, &req)?;
    if let Some(event) = &r.event {
        println!("{}:", event.name);
    }
    print!("{}", display::format_changes(&r.changes, None));
    match &r.event {
        Some(event) if can_prompt() => offer_event_actions(slug, event, r.actions, engine),
        _ => Ok(()),
    }
}

/// The actions available now that may be performed during `event_id`.
fn offered<'a>(actions: &'a [ActionEntry], event_id: &str) -> Vec<&'a ActionEntry> {
    actions
        .iter()
        .filter(|a| a.available && a.during_event(event_id))
        .collect()
}

/// Offers the event's actions until the player declines or none is left.
/// A refused action ends the offers: its error is already printed.
fn offer_event_actions(
    slug: &str,
    event: &EventRef,
    mut actions: Vec<ActionEntry>,
    engine: &mut Engine,
) -> CmdResult {
    while let Some(action) = choose_action(&offered(&actions, &event.id)) {
        let req = Request::CharactersPerform {
            character: slug,
            action: &action,
            during: Some(&event.id),
        };
        actions = perform(&req, engine)?.actions;
    }
    Ok(())
}

/// Asks which of `offered` to perform: yes or no for one, a number for
/// several (0 to stop). `None` when the player stops or none is offered.
fn choose_action(offered: &[&ActionEntry]) -> Option<String> {
    match offered {
        [] => None,
        [only] => prompt_yes_no(&format!("{}?", only.name))
            .filter(|yes| *yes)
            .map(|_| only.id.clone()),
        several => choose_numbered(several),
    }
}

/// Lists `several` numbered and asks for one, 0 to stop, until the
/// answer is in range.
fn choose_numbered(several: &[&ActionEntry]) -> Option<String> {
    for (i, action) in several.iter().enumerate() {
        println!("  {}. {}", i + 1, action.name);
    }
    loop {
        let input = prompt_integer("Perform which? (0 to stop)")?;
        match pick(input, several.len()) {
            Some(pick) => return pick.map(|i| several[i].id.clone()),
            None => eprintln!("Pick 1 to {}, or 0 to stop.", several.len()),
        }
    }
}

/// A 1-based pick out of `len`: `Some(Some(index))`, `Some(None)` for 0
/// (stop), `None` when out of range.
fn pick(input: i64, len: usize) -> Option<Option<usize>> {
    match usize::try_from(input) {
        Ok(0) => Some(None),
        Ok(n) if n <= len => Some(Some(n - 1)),
        _ => None,
    }
}

/// `characters perform <slug> <action> [--during <event>]`, with the
/// tokens after `perform`.
pub(crate) fn handle_perform(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    let (character, action, during) = match tokens {
        [slug, action] => (*slug, *action, None),
        [slug, action, "--during", event] => (*slug, *action, Some(*event)),
        _ => {
            return Err(fail(
                "Expected `characters perform <slug> <action> [--during <event>]`.",
            ));
        }
    };
    let req = Request::CharactersPerform {
        character,
        action,
        during,
    };
    perform(&req, engine).map(|_| ())
}

/// Performs the action `req` names and prints what it rolled and changed,
/// returning the reply for a caller offering more.
pub(crate) fn perform(req: &Request<'_>, engine: &mut Engine) -> Result<ChangeResponse, Failed> {
    let r = call_or_report::<ChangeResponse>(engine, req)?;
    if let Some(result) = &r.result {
        print!("{}", display::format_action_result(result));
    }
    print!("{}", display::format_changes(&r.changes, None));
    Ok(r)
}

/// Sends a change and prints what it did.
pub(super) fn change(req: &Request<'_>, engine: &mut Engine) -> CmdResult {
    let r = call_or_report::<ChangeResponse>(engine, req)?;
    print!("{}", display::format_changes(&r.changes, r.overflow));
    Ok(())
}

/// A whole number, 0 or more, that fits the `i64` every resource value is
/// read back as: a larger one would be saved, then break every reply and
/// sheet that shows it.
pub(super) fn parse_amount(amount: &str) -> Result<i64, Failed> {
    amount
        .parse::<i64>()
        .ok()
        .filter(|n| *n >= 0)
        .ok_or_else(|| {
            fail(format!(
                "Error: amount must be a whole number from 0 to {}, got: {amount}",
                i64::MAX
            ))
        })
}

fn list(req: &Request<'_>, engine: &mut Engine) -> CmdResult {
    let r = call_or_report::<ResourcesResponse>(engine, req)?;
    if r.resources.is_empty() && r.actions.is_empty() {
        println!("No resources.");
    }
    print!(
        "{}{}",
        display::format_resources(&r.resources),
        display::format_actions(&r.actions)
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn action(id: &str, available: bool, during: &[&str]) -> ActionEntry {
        ActionEntry {
            id: id.to_string(),
            name: id.to_string(),
            available,
            error: None,
            during: (!during.is_empty()).then(|| {
                during
                    .iter()
                    .map(|e| EventRef {
                        id: e.to_string(),
                        name: e.to_string(),
                    })
                    .collect()
            }),
        }
    }

    #[test]
    fn an_event_offers_only_its_available_actions() {
        let actions = [
            action("spend_hit_die_d8", true, &["short_rest"]),
            action("spend_hit_die_d10", false, &["short_rest"]),
            action("regain_hit_die_d8", true, &["long_rest"]),
            action("second_wind", true, &[]),
        ];
        let ids: Vec<&str> = offered(&actions, "short_rest")
            .iter()
            .map(|a| a.id.as_str())
            .collect();
        assert_eq!(ids, ["spend_hit_die_d8"]);
    }

    #[test]
    fn an_amount_is_a_whole_number_that_fits_an_i64() {
        assert_eq!(parse_amount("0"), Ok(0));
        assert_eq!(parse_amount("9223372036854775807"), Ok(i64::MAX));
        for bad in [
            "-3",
            "ten",
            "1.5",
            "9223372036854775808",
            "18446744073709551615",
        ] {
            assert_eq!(parse_amount(bad), Err(Failed), "{bad} should be refused");
        }
    }

    #[test]
    fn a_pick_is_1_based_with_0_to_stop() {
        assert_eq!(pick(0, 2), Some(None));
        assert_eq!(pick(1, 2), Some(Some(0)));
        assert_eq!(pick(2, 2), Some(Some(1)));
        assert_eq!(pick(3, 2), None);
        assert_eq!(pick(-1, 2), None);
    }
}
