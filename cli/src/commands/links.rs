//! `characters link` and `characters unlink`: a saved character holding
//! another, instantiated from a concept (a Wild Shape form, a familiar),
//! under a label. Showing one is `characters show <slug> --linked <label>`.

use super::characters::take_name;
use super::{CmdResult, Failed, call_or_report, fail};
use crate::engine::Engine;
use crate::protocol::{LinkResult, Request};

const LINK_USAGE: &str = "Try `characters link --help`.";

pub(super) fn handle(verb: &str, tokens: &[&str], engine: &mut Engine) -> CmdResult {
    let req = match verb {
        "link" => parse_link(tokens)?,
        _ => parse_unlink(tokens)?,
    };
    let r = call_or_report::<LinkResult>(engine, &req.request())?;
    match req {
        Parsed::Link { .. } => println!("Linked {} to {} as {}.", r.name, r.character, r.label),
        Parsed::Unlink { .. } => {
            println!("Unlinked {} ({}) from {}.", r.label, r.name, r.character)
        }
    }
    Ok(())
}

enum Parsed<'a> {
    Link {
        character: &'a str,
        label: &'a str,
        concept_type: &'a str,
        concept_id: &'a str,
        name: Option<String>,
    },
    Unlink {
        character: &'a str,
        label: &'a str,
    },
}

impl Parsed<'_> {
    fn request(&self) -> Request<'_> {
        match self {
            Parsed::Link {
                character,
                label,
                concept_type,
                concept_id,
                name,
            } => Request::CharactersLink {
                character,
                label,
                concept_type,
                concept_id,
                name: name.as_deref(),
            },
            Parsed::Unlink { character, label } => Request::CharactersUnlink { character, label },
        }
    }
}

/// `<slug> <label> <type> <concept> [--name <name>]`.
fn parse_link<'a>(tokens: &[&'a str]) -> Result<Parsed<'a>, Failed> {
    let (rest, name) = take_name(tokens, LINK_USAGE)?;
    if let Some(flag) = rest.iter().find(|t| t.starts_with('-')) {
        return Err(fail(format!("Unknown flag '{flag}'. {LINK_USAGE}")));
    }
    match rest.as_slice() {
        [character, label, concept_type, concept_id] => Ok(Parsed::Link {
            character,
            label,
            concept_type,
            concept_id,
            name,
        }),
        _ => Err(fail(format!(
            "Expected a character, a label, a concept type and a concept. {LINK_USAGE}"
        ))),
    }
}

/// `<slug> <label>`.
fn parse_unlink<'a>(tokens: &[&'a str]) -> Result<Parsed<'a>, Failed> {
    match tokens {
        [character, label] => Ok(Parsed::Unlink { character, label }),
        _ => Err(fail(
            "Expected a character and a label. Try `characters unlink --help`.",
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::{Parsed, parse_link, parse_unlink};

    #[test]
    fn link_takes_a_character_label_and_concept_with_an_optional_name() {
        let Ok(Parsed::Link {
            character,
            label,
            concept_type,
            concept_id,
            name,
        }) = parse_link(&[
            "elora", "familiar", "creature", "mastiff", "--name", "Big", "Biscuit",
        ])
        else {
            panic!("expected a link");
        };
        assert_eq!(
            (character, label, concept_type, concept_id, name.as_deref()),
            (
                "elora",
                "familiar",
                "creature",
                "mastiff",
                Some("Big Biscuit")
            )
        );
        assert!(matches!(
            parse_link(&["elora", "wild_shape", "creature", "wolf"]),
            Ok(Parsed::Link { name: None, .. })
        ));
    }

    #[test]
    fn link_and_unlink_reject_the_wrong_arguments() {
        assert!(parse_link(&["elora", "wild_shape", "creature"]).is_err());
        assert!(parse_link(&["elora", "wild_shape", "creature", "wolf", "--save"]).is_err());
        assert!(parse_unlink(&["elora"]).is_err());
        assert!(parse_unlink(&["elora", "a", "b"]).is_err());
        assert!(matches!(
            parse_unlink(&["elora", "wild_shape"]),
            Ok(Parsed::Unlink {
                label: "wild_shape",
                ..
            })
        ));
    }
}
