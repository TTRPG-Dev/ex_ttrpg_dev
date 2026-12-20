//! Table play: `characters resources`, listing a character's resources
//! and what it can do with them.

use super::{CmdResult, call_or_report, fail};
use crate::display;
use crate::engine::Engine;
use crate::protocol::{Request, ResourcesResponse};

/// `characters resources ...`, with the tokens after `resources`.
pub(crate) fn handle_resources(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    match tokens {
        [slug] => list(slug, engine),
        _ => Err(fail(
            "Expected a character. Try `characters resources --help`.",
        )),
    }
}

fn list(slug: &str, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersResources { character: slug };
    let r = call_or_report::<ResourcesResponse>(engine, &req)?;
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
