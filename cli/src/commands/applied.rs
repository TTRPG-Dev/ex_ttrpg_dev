//! Table play: `characters apply`, `characters remove` and
//! `characters pass-time`.

use super::resources::{change, parse_amount};
use super::{CmdResult, Failed, fail};
use crate::engine::Engine;
use crate::protocol::{EndsOn, Lasts, Request};

const APPLY_USAGE: &str = "Expected `characters apply <slug> <type> <id> [--level <n> | --add-levels <n>] [--lasts <n> <unit>] [--ends-on <event>[:<after>] ...]`.";

/// `characters apply`'s flags.
#[derive(Debug, Default, PartialEq)]
struct ApplyFlags<'a> {
    level: Option<i64>,
    add_levels: Option<i64>,
    lasts: Option<Lasts<'a>>,
    ends_on: Option<Vec<EndsOn<'a>>>,
}

/// `characters apply <slug> <type> <id> [flags]`, with the tokens after
/// `apply`.
pub(crate) fn handle_apply(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    let [slug, concept_type, concept_id, flags @ ..] = tokens else {
        return Err(fail(APPLY_USAGE));
    };
    let flags = parse_apply_flags(flags)?;
    let req = Request::CharactersApply {
        character: slug,
        concept_type,
        concept_id,
        level: flags.level,
        add_levels: flags.add_levels,
        lasts: flags.lasts,
        ends_on: flags.ends_on,
    };
    change(&req, engine)
}

/// `characters remove <slug> <type> <id>`, with the tokens after `remove`.
pub(crate) fn handle_remove(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    let [slug, concept_type, concept_id] = tokens else {
        return Err(fail("Expected `characters remove <slug> <type> <id>`."));
    };
    let req = Request::CharactersRemove {
        character: slug,
        concept_type,
        concept_id,
    };
    change(&req, engine)
}

/// `characters pass-time <slug> <amount> <unit>`, with the tokens after
/// `pass-time`.
pub(crate) fn handle_pass_time(tokens: &[&str], engine: &mut Engine) -> CmdResult {
    let [slug, amount, unit] = tokens else {
        return Err(fail(
            "Expected `characters pass-time <slug> <amount> <unit>`.",
        ));
    };
    let req = Request::CharactersPassTime {
        character: slug,
        amount: parse_amount(amount)?,
        unit,
    };
    change(&req, engine)
}

/// Reads the flags in any order. `--ends-on` may be given more than once;
/// the others once each. Values are checked here only as far as their
/// shape (a number is a number); the engine refuses the rest with a reason.
fn parse_apply_flags<'a>(flags: &[&'a str]) -> Result<ApplyFlags<'a>, Failed> {
    let mut parsed = ApplyFlags::default();
    let mut rest = flags;
    while !rest.is_empty() {
        rest = match rest {
            ["--level", n, tail @ ..] if parsed.level.is_none() => {
                parsed.level = Some(parse_number(n)?);
                tail
            }
            ["--add-levels", n, tail @ ..] if parsed.add_levels.is_none() => {
                parsed.add_levels = Some(parse_number(n)?);
                tail
            }
            ["--lasts", amount, unit, tail @ ..] if parsed.lasts.is_none() => {
                let amount = parse_number(amount)?;
                parsed.lasts = Some(Lasts { amount, unit });
                tail
            }
            ["--ends-on", spec, tail @ ..] => {
                let entry = parse_ends_on(spec);
                parsed.ends_on.get_or_insert_with(Vec::new).push(entry);
                tail
            }
            _ => return Err(fail(APPLY_USAGE)),
        };
    }
    Ok(parsed)
}

/// "turn_end" (after 1) or "turn_end:10". Only a number after the last
/// ':' is a count, so an event id containing ':' ("phase:end",
/// "phase:end:2") still works; anything else is all event id, and the
/// engine refuses it if the system has no such event.
fn parse_ends_on(spec: &str) -> EndsOn<'_> {
    match spec.rsplit_once(':') {
        Some((event, after)) => match after.parse::<i64>() {
            Ok(after) => EndsOn { event, after },
            Err(_) => EndsOn {
                event: spec,
                after: 1,
            },
        },
        None => EndsOn {
            event: spec,
            after: 1,
        },
    }
}

fn parse_number(token: &str) -> Result<i64, Failed> {
    token
        .parse::<i64>()
        .map_err(|_| fail(format!("Error: expected a whole number, got: {token}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn apply_flags_come_in_any_order_and_ends_on_repeats() {
        let flags = parse_apply_flags(&[
            "--ends-on",
            "turn_end:10",
            "--lasts",
            "1",
            "hour",
            "--add-levels",
            "-1",
            "--ends-on",
            "long_rest",
        ])
        .unwrap();
        assert_eq!(
            flags,
            ApplyFlags {
                level: None,
                add_levels: Some(-1),
                lasts: Some(Lasts {
                    amount: 1,
                    unit: "hour"
                }),
                ends_on: Some(vec![
                    EndsOn {
                        event: "turn_end",
                        after: 10
                    },
                    EndsOn {
                        event: "long_rest",
                        after: 1
                    },
                ]),
            }
        );
        assert_eq!(parse_apply_flags(&[]).unwrap(), ApplyFlags::default());
    }

    #[test]
    fn ends_on_counts_only_a_number_after_the_last_colon() {
        let ends_on = |event, after| EndsOn { event, after };
        assert_eq!(parse_ends_on("turn_end"), ends_on("turn_end", 1));
        assert_eq!(parse_ends_on("turn_end:10"), ends_on("turn_end", 10));
        assert_eq!(parse_ends_on("phase:end"), ends_on("phase:end", 1));
        assert_eq!(parse_ends_on("phase:end:2"), ends_on("phase:end", 2));
        assert_eq!(parse_ends_on("turn_end:soon"), ends_on("turn_end:soon", 1));
    }

    #[test]
    fn apply_flags_refuse_bad_numbers_repeats_and_unknown_flags() {
        for bad in [
            &["--level", "two"][..],
            &["--level", "1", "--level", "2"],
            &["--lasts", "1"],
            &["--forever"],
        ] {
            assert_eq!(
                parse_apply_flags(bad),
                Err(Failed),
                "{bad:?} should be refused"
            );
        }
    }
}
