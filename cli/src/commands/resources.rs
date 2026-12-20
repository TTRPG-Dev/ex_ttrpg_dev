//! Table play: `characters resources` (listing, spend, restore, temp),
//! `characters event` and `characters perform`.

use super::{CmdResult, Failed, call_or_report, fail};
use crate::display;
use crate::engine::Engine;
use crate::protocol::{ChangeResponse, Request, ResourcesResponse};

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
    Ok(())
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

fn change(req: &Request<'_>, engine: &mut Engine) -> CmdResult {
    let r = call_or_report::<ChangeResponse>(engine, req)?;
    print!("{}", display::format_changes(&r.changes, r.overflow));
    Ok(())
}

fn parse_amount(amount: &str) -> Result<u64, Failed> {
    amount.parse::<u64>().map_err(|_| {
        fail(format!(
            "Error: amount must be a whole number, 0 or more, got: {amount}"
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
