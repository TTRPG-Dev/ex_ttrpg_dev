use serde_json::json;

use super::applied::{handle_apply, handle_pass_time, handle_remove};
use super::build::{
    ChoiceResolution, handle_characters_build, prompt_choice_value, report_table_result,
};
use super::inventory::handle_inventory;
use super::links;
use super::resources::{handle_event, handle_perform, handle_resources};
use super::table::{self, COMMAND_TABLE};
use super::{
    CharacterAwardArgs, CmdResult, ConceptRollArgs, DisplayMode, Failed, call_or_report, fail,
    require_terminal,
};
use crate::display;
use crate::engine::Engine;
use crate::prompts::{can_prompt, prompt_integer, prompt_yes_no};
use crate::protocol::{
    CharacterData, CharacterSummary, CharactersList, ChoicesResponse, ConceptRollResult,
    CopiedCharacter, InventoryResponse, PendingChoice, PreparationStateResponse,
    RandomResolveResult, Request, SaveResult,
};

pub(crate) fn handle_characters(
    tokens: &[&str],
    session_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let (tokens, display_mode) = strip_display_flags(tokens, session_mode);
    let tokens = tokens.as_slice();
    if table::dispatch_help(tokens, "characters") {
        return Ok(());
    }
    match tokens {
        ["list"] => handle_characters_list(None, engine),
        ["list", "--system", system] => handle_characters_list(Some(system), engine),
        ["gen", rest @ ..] => handle_characters_gen(parse_gen_args(rest)?, engine),
        ["instantiate", rest @ ..] => handle_characters_instantiate(rest, display_mode, engine),
        ["build", system] => handle_characters_build(system, engine),
        ["show", rest @ ..] => handle_characters_show(rest, display_mode, engine),
        [verb @ ("link" | "unlink"), rest @ ..] => links::handle(verb, rest, engine),
        ["roll", slug, roll_id, concept_id, flags @ ..] => {
            handle_characters_roll(slug, roll_args(roll_id, concept_id, flags)?, engine)
        }
        ["award", slug, award_id] => {
            handle_characters_award_no_value(slug, award_id, display_mode, engine)
        }
        ["award", slug, award_id, value] => handle_characters_award(
            slug,
            CharacterAwardArgs {
                award_id,
                value_str: value,
            },
            display_mode,
            engine,
        ),
        ["level-up", slug] => handle_characters_level_up(slug, None, display_mode, engine),
        ["level-up", slug, class] => {
            handle_characters_level_up(slug, Some(class), display_mode, engine)
        }
        ["level-up", ..] => Err(fail(
            "Expected a character and an optional class. Try `characters level-up --help`.",
        )),
        ["copy", slug] => handle_characters_copy(slug, None, engine),
        ["copy", slug, new_slug] => handle_characters_copy(slug, Some(new_slug), engine),
        ["copy", ..] => Err(fail(
            "Expected a character and an optional new slug. Try `characters copy --help`.",
        )),
        ["delete", slug] => handle_characters_delete(slug, engine),
        ["delete-all", rest @ ..] => {
            handle_characters_delete_all(engine, parse_delete_all_flags(rest)?)
        }
        ["choices", slug] => handle_characters_choices(slug, display_mode, engine),
        ["resolve_choice", rest @ ..] => dispatch_resolve_choice(rest, display_mode, engine),
        ["inventory", rest @ ..] => handle_inventory(rest, engine),
        ["spells", slug] => handle_characters_spells(slug, engine),
        ["resources", rest @ ..] => handle_resources(rest, engine),
        ["event", rest @ ..] => handle_event(rest, engine),
        ["perform", rest @ ..] => handle_perform(rest, engine),
        ["apply", rest @ ..] => handle_apply(rest, engine),
        ["remove", rest @ ..] => handle_remove(rest, engine),
        ["pass-time", rest @ ..] => handle_pass_time(rest, engine),
        ["prepare", slug, rest @ ..] => {
            let (class, items) = parse_prepare_args(rest)?;
            handle_prepare(slug, &items, class, engine)
        }
        [] | ["--help"] => print_characters_usage(),
        [unknown, ..] => Err(fail(format!(
            "Unknown subcommand '{unknown}'. Try `characters --help`."
        ))),
    }
}

/// Lists every `characters` subcommand's usage, pulled from the same
/// `COMMAND_TABLE` row each subcommand's own `--help` prints from (see
/// `table::dispatch_help`).
// "characters inventory"'s own usage already lists these as continuation
// lines; their standalone rows are skipped in the overview below so it
// doesn't show each of them twice.
const COVERED_BY_INVENTORY_USAGE: &[&str] = &[
    "characters inventory add",
    "characters inventory set",
    "characters resources spend",
    "characters resources restore",
    "characters resources temp",
];

/// Always succeeds; returns a [`CmdResult`] so dispatch can end with it.
fn print_characters_usage() -> CmdResult {
    println!("Usage:");
    for spec in COMMAND_TABLE {
        if !spec.path.starts_with("characters ") {
            continue;
        }
        if COVERED_BY_INVENTORY_USAGE.contains(&spec.path) {
            continue;
        }
        println!("  {}", spec.usage);
    }
    Ok(())
}

/// Pulls `--verbose`/`--succinct` out of the token stream before subcommand
/// dispatch, so they can appear anywhere in a `characters` invocation
/// regardless of which subcommand follows — intentionally including
/// subcommands (`list`, `delete`, `gen`, ...) that don't take a
/// `DisplayMode` and so end up ignoring the result. This is deliberately
/// more permissive than `delete-all`'s own flag parser
/// (`parse_delete_all_flags`), which rejects any flag it doesn't recognize;
/// these two are treated as cross-cutting session flags rather than
/// per-subcommand arguments.
fn strip_display_flags<'a>(
    tokens: &[&'a str],
    session_mode: DisplayMode,
) -> (Vec<&'a str>, DisplayMode) {
    let mut mode = session_mode;
    let mut remaining = Vec::new();
    for &t in tokens {
        match t {
            "--verbose" => mode = DisplayMode::Verbose,
            "--succinct" => mode = DisplayMode::Succinct,
            other => remaining.push(other),
        }
    }
    (remaining, mode)
}

struct DeleteAllArgs<'a> {
    yes: bool,
    system: Option<&'a str>,
}

fn parse_delete_all_flags<'a>(tokens: &[&'a str]) -> Result<DeleteAllArgs<'a>, Failed> {
    let mut yes = false;
    let mut system = None;
    let mut i = 0;
    while i < tokens.len() {
        match tokens[i] {
            "--yes" | "-y" => yes = true,
            "--system" => {
                i += 1;
                match tokens.get(i) {
                    Some(s) => system = Some(*s),
                    None => return Err(fail("Error: --system requires a value")),
                }
            }
            unknown => {
                return Err(fail(format!(
                    "Unknown flag '{unknown}'. Try `characters delete-all --help`."
                )));
            }
        }
        i += 1;
    }
    Ok(DeleteAllArgs { yes, system })
}

#[derive(Debug, PartialEq)]
struct GenArgs<'a> {
    system: &'a str,
    save: bool,
}

/// `<system> [--save]`, flag in any position.
fn parse_gen_args<'a>(tokens: &[&'a str]) -> Result<GenArgs<'a>, Failed> {
    let mut save = false;
    let mut system = None;
    for &t in tokens {
        match t {
            "--save" => save = true,
            flag if flag.starts_with('-') => {
                return Err(fail(format!(
                    "Unknown flag '{flag}'. Try `characters gen --help`."
                )));
            }
            s if system.is_none() => system = Some(s),
            extra => {
                return Err(fail(format!(
                    "Unexpected argument '{extra}'. Try `characters gen --help`."
                )));
            }
        }
    }
    let system = system.ok_or_else(|| fail("Missing system. Try `characters gen --help`."))?;
    Ok(GenArgs { system, save })
}

struct InstantiateArgs<'a> {
    system: &'a str,
    concept_type: &'a str,
    concept_id: &'a str,
    name: Option<String>,
    save: bool,
}

const INSTANTIATE_USAGE: &str = "Try `characters instantiate --help`.";

/// `<system> <type> <id> [--name <name>] [--save]`, flags in any order
/// after the positionals.
fn parse_instantiate_args<'a>(tokens: &[&'a str]) -> Result<InstantiateArgs<'a>, Failed> {
    let (rest, name) = take_name(tokens, INSTANTIATE_USAGE)?;
    if let Some(flag) = rest.iter().find(|t| t.starts_with('-') && **t != "--save") {
        return Err(fail(format!("Unknown flag '{flag}'. {INSTANTIATE_USAGE}")));
    }
    let save = rest.contains(&"--save");
    let positionals: Vec<&str> = rest.into_iter().filter(|t| !t.starts_with('-')).collect();
    match positionals.as_slice() {
        [system, concept_type, concept_id] => Ok(InstantiateArgs {
            system,
            concept_type,
            concept_id,
            name,
            save,
        }),
        [_, _, _, extra, ..] => Err(fail(format!(
            "Unexpected argument '{extra}'. {INSTANTIATE_USAGE}"
        ))),
        _ => Err(fail(format!(
            "Expected a system, a concept type and a concept. {INSTANTIATE_USAGE}"
        ))),
    }
}

/// Splits `--name` out of `tokens`, returning the other tokens and the
/// name. The REPL splits input on whitespace and has no quoting, so the
/// name is every word after `--name` up to the next flag:
/// `--name Grey Fang --save`. So a name can't start with `-`: that word
/// would read as a flag.
/// `usage` points at the command's `--help` in errors.
pub(super) fn take_name<'a>(
    tokens: &[&'a str],
    usage: &str,
) -> Result<(Vec<&'a str>, Option<String>), Failed> {
    let Some(at) = tokens.iter().position(|t| *t == "--name") else {
        return Ok((tokens.to_vec(), None));
    };
    let after = &tokens[at + 1..];
    let len = after
        .iter()
        .position(|t| t.starts_with('-'))
        .unwrap_or(after.len());
    if len == 0 {
        let problem = match after.first() {
            Some(word) if !word.starts_with("--") => {
                format!("A name can't start with '-' ('{word}').")
            }
            _ => "--name needs a name.".to_string(),
        };
        return Err(fail(format!("{problem} {usage}")));
    }
    let rest: Vec<&str> = tokens[..at].iter().chain(&after[len..]).copied().collect();
    if rest.contains(&"--name") {
        return Err(fail(format!("--name given twice. {usage}")));
    }
    Ok((rest, Some(after[..len].join(" "))))
}

/// Like `gen`, but from a concept with fixed values (a creature) instead
/// of rolled: shown, then saved with `--save` or if the user says so.
fn handle_characters_instantiate(
    tokens: &[&str],
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let args = parse_instantiate_args(tokens)?;
    let req = Request::CharactersInstantiate {
        system: args.system,
        concept_type: args.concept_type,
        concept_id: args.concept_id,
        name: args.name.as_deref(),
        display_mode: display_mode.as_str(),
    };
    let character = call_or_report::<CharacterData>(engine, &req)?;
    show_and_offer_save(&character, args.save, engine)
}

/// With `--save` the character is saved without asking, so `gen` can run
/// where nobody can answer the prompt.
fn handle_characters_gen(args: GenArgs, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersGen {
        system: args.system,
    };
    let character = call_or_report::<CharacterData>(engine, &req)?;
    show_and_offer_save(&character, args.save, engine)
}

/// Shows an unsaved character the engine holds under a `temp_id`, then
/// saves it: straight away with `save` (`--save`), otherwise if the user
/// says so.
fn show_and_offer_save(character: &CharacterData, save: bool, engine: &mut Engine) -> CmdResult {
    display::print_character(character);
    // Without a `temp_id` there's nothing to save. That's only a failure
    // if saving was asked for: otherwise a script would see `--save`
    // succeed with nothing saved.
    let Some(temp_id) = &character.temp_id else {
        if save {
            return Err(fail("Error: the engine returned no character to save"));
        }
        return Ok(());
    };
    // Checked here, after generating, rather than up front: the character
    // is still shown, and nothing has been saved.
    if !save && !can_prompt() {
        return Err(fail(
            "Error: no terminal to ask \"Save this character?\"; pass --save to save it",
        ));
    }
    let save = save || prompt_yes_no("Save this character?").unwrap_or(false);
    if save {
        let save_req = Request::CharactersSave { temp_id };
        let saved = engine
            .call::<_, SaveResult>(&save_req)
            .map_err(|e| fail(format!("Error saving: {e}")))?;
        println!("Saved as '{}'.", saved.slug);
    }
    Ok(())
}

fn handle_characters_list(system: Option<&&str>, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersList {
        system: system.copied(),
    };
    let empty_msg = match system {
        Some(s) => format!(
            "No saved characters found for system `{s}`. Run `characters gen {s}` to create one."
        ),
        None => "No saved characters found. Run `characters gen <system>` to create one.".into(),
    };
    let r = call_or_report::<CharactersList>(engine, &req)?;
    display::print_characters_list(&r.characters, &empty_msg);
    Ok(())
}

fn confirm_delete_character(character: &CharacterSummary, yes: bool) -> Option<bool> {
    if yes {
        Some(true)
    } else {
        let question = format!("Delete \"{}\" ({})? [y/N]", character.name, character.slug);
        prompt_yes_no(&question)
    }
}

/// A failed delete doesn't stop the rest: each character is its own
/// delete, and the command fails at the end if any of them did.
fn handle_characters_delete_all(engine: &mut Engine, args: DeleteAllArgs) -> CmdResult {
    let req = Request::CharactersList {
        system: args.system,
    };
    let characters = call_or_report::<CharactersList>(engine, &req)?.characters;
    if characters.is_empty() {
        println!("No saved characters found.");
        return Ok(());
    }
    if !args.yes && !can_prompt() {
        return Err(fail(
            "Error: no terminal to confirm the deletes; pass -y to delete without asking",
        ));
    }
    let mut result = Ok(());
    for character in &characters {
        match confirm_delete_character(character, args.yes) {
            Some(true) => result = result.and(handle_characters_delete(&character.slug, engine)),
            Some(false) => println!("Skipped {}", character.slug),
            None => break,
        }
    }
    result
}

/// The engine picks the slug when none is given, names the copy, and
/// refuses a taken or malformed slug; the CLI repeats none of those rules.
fn handle_characters_copy(slug: &str, new_slug: Option<&str>, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersCopy {
        character: slug,
        slug: new_slug,
    };
    let r = call_or_report::<CopiedCharacter>(engine, &req)?;
    println!("Copied {} to {} (\"{}\")", r.copied, r.created, r.name);
    Ok(())
}

fn handle_characters_delete(slug: &str, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersDelete { character: slug };
    let r = call_or_report::<crate::protocol::DeletedCharacter>(engine, &req)?;
    println!("Deleted character: {}", r.deleted);
    Ok(())
}

/// `<slug> [--linked <label>]`: a saved character, or the character it
/// holds under `label`.
fn handle_characters_show(
    tokens: &[&str],
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let (slug, linked) = match tokens {
        [slug] => (*slug, None),
        [slug, "--linked", label] => (*slug, Some(*label)),
        _ => {
            return Err(fail(
                "Expected a character and an optional --linked <label>. Try `characters show --help`.",
            ));
        }
    };
    let req = Request::CharactersShow {
        character: slug,
        linked,
        display_mode: display_mode.as_str(),
    };
    let c = call_or_report::<CharacterData>(engine, &req)?;
    display::page_output(&display::format_character(&c));
    Ok(())
}

/// `characters roll <slug> <roll> <concept> [flags]`'s arguments.
fn roll_args<'a>(
    roll_id: &'a str,
    concept_id: &'a str,
    flags: &[&'a str],
) -> Result<ConceptRollArgs<'a>, Failed> {
    let (critical, source) = parse_roll_flags(flags)?;
    Ok(ConceptRollArgs {
        roll_id,
        concept_id,
        critical,
        source,
    })
}

/// `characters roll`'s flags, in either order: `--critical`, and
/// `--source <id>` for a spell held from more than one source.
fn parse_roll_flags<'a>(flags: &[&'a str]) -> Result<(bool, Option<&'a str>), Failed> {
    match flags {
        [] => Ok((false, None)),
        ["--critical"] => Ok((true, None)),
        ["--source", id] => Ok((false, Some(id))),
        ["--critical", "--source", id] | ["--source", id, "--critical"] => Ok((true, Some(id))),
        _ => Err(fail(
            "Expected `characters roll <slug> <roll> <concept> [--critical] [--source <id>]`.",
        )),
    }
}

fn handle_characters_roll(slug: &str, args: ConceptRollArgs<'_>, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersRoll {
        character: slug,
        roll: args.roll_id,
        concept: args.concept_id,
        critical: args.critical.then_some(true),
        source: args.source,
    };
    let result = call_or_report::<ConceptRollResult>(engine, &req)?;
    print!("{}", display::format_roll(&result));
    Ok(())
}

fn handle_characters_award(
    slug: &str,
    args: CharacterAwardArgs<'_>,
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    // Send value as integer if it parses as one, otherwise as a string.
    // The server uses the award's value_type to validate; string values support
    // future award types (equipment IDs, feat names, etc.).
    let mode = display_mode.as_str();
    let value = if let Ok(n) = args.value_str.parse::<i64>() {
        json!(n)
    } else {
        json!(args.value_str)
    };
    let req = Request::CharactersAward {
        character: slug,
        award: args.award_id,
        value: Some(value),
        display_mode: mode,
    };
    let c = call_or_report::<CharacterData>(engine, &req)?;
    display::print_character(&c);
    if !c.pending_choices.is_empty() {
        display::print_pending_choices(&c.pending_choices);
    }
    Ok(())
}

fn handle_characters_award_no_value(
    slug: &str,
    award_id: &str,
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let mode = display_mode.as_str();
    let req = Request::CharactersAward {
        character: slug,
        award: award_id,
        value: None,
        display_mode: mode,
    };
    let c = call_or_report::<CharacterData>(engine, &req)?;
    display::print_character(&c);
    if let Some(xp) = c.awarded_xp {
        println!("Awarded {award_id}: +{xp} XP");
    }
    if !c.pending_choices.is_empty() {
        display::print_pending_choices(&c.pending_choices);
    }
    Ok(())
}

fn handle_characters_level_up(
    slug: &str,
    class: Option<&str>,
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let req = Request::CharactersLevelUp {
        character: slug,
        class,
        display_mode: display_mode.as_str(),
    };
    let c = call_or_report::<CharacterData>(engine, &req)?;
    display::print_character(&c);
    if !c.pending_choices.is_empty() {
        display::print_pending_choices(&c.pending_choices);
    }
    Ok(())
}

fn format_resolution_line(r: &crate::protocol::ResolutionEntry) -> String {
    let level_str = r
        .earned_at_level
        .map(|l| format!(" (level {l})"))
        .unwrap_or_default();
    match resolution_detail(r) {
        Some(detail) => format!("  • {}: {}{}", r.name, detail, level_str),
        None => format!("  • {}{}", r.name, level_str),
    }
}

/// What a choice was resolved to: a concept (by name, else ID), a table's
/// text, or a value with its method.
fn resolution_detail(r: &crate::protocol::ResolutionEntry) -> Option<String> {
    let value = || Some(format!("{} ({})", r.rolled_value?, r.method.as_deref()?));
    r.selection_name
        .clone()
        .or_else(|| r.selection_id.clone())
        .or_else(|| r.text.clone())
        .or_else(value)
}

fn handle_characters_random_resolve(
    slug: &str,
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let req = Request::CharactersRandomResolve {
        character: slug,
        display_mode: display_mode.as_str(),
    };
    let result = call_or_report::<RandomResolveResult>(engine, &req)?;
    let header = format!("# {}\n\n", result.name);
    let body = display::format_character_lists(&result.character_lists);
    display::page_output(&format!("{header}{body}"));
    if result.resolutions.is_empty() {
        println!("No pending choices to resolve.");
    } else {
        println!("\nResolved {} choice(s):", result.resolutions.len());
        for r in &result.resolutions {
            println!("{}", format_resolution_line(r));
        }
    }
    Ok(())
}

fn handle_characters_choices(
    slug: &str,
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let req = Request::CharactersChoices {
        character: slug,
        display_mode: display_mode.as_str(),
    };
    let r = call_or_report::<ChoicesResponse>(engine, &req)?;
    if r.pending_choices.is_empty() {
        println!("No pending choices.");
    } else {
        display::print_pending_choices(&r.pending_choices);
    }
    Ok(())
}

/// The `resolve_choice` request for a pending choice and its answer. A
/// choice with a scope (a sub-choice) takes a selection or table answer;
/// a building choice takes a selection; one with neither is a
/// progression, which takes a selection or value. An answer the choice
/// can't take fails here, with the choice's name, rather than reach the
/// engine as an empty or wrong selection.
pub(crate) fn build_resolve_choice_request<'a>(
    slug: &'a str,
    choice: &'a PendingChoice,
    resolution: &'a ChoiceResolution,
) -> Result<Request<'a>, Failed> {
    if choice.building_choice {
        return match resolution {
            ChoiceResolution::Option(selection) => Ok(Request::resolve_building_choice(
                slug, &choice.id, selection,
            )),
            _ => Err(fail(format!(
                "Error: '{}' is answered by picking one of its options.",
                choice.name
            ))),
        };
    }
    if let (Some(scope_type), Some(scope_id)) = (&choice.scope_type, &choice.scope_id) {
        return Ok(Request::resolve_choice_scope(
            slug,
            (scope_type, scope_id),
            &choice.id,
            resolution.choice_answer(),
        ));
    }
    let (value, selection): (i64, &str) = match resolution {
        ChoiceResolution::Option(selection) => (0, selection),
        ChoiceResolution::Value { value, method } => (*value, method),
        ChoiceResolution::Table(_) => {
            return Err(fail(format!(
                "Error: '{}' rolls on a table but names no concept it belongs to, \
                 so it can't be answered.",
                choice.name
            )));
        }
    };
    Ok(Request::resolve_choice_progression(
        slug, &choice.id, value, selection,
    ))
}

fn dispatch_resolve_choice(
    rest: &[&str],
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    match rest {
        // A bare `--help` here is already intercepted by
        // `table::dispatch_help` before dispatch reaches this match.
        [slug] => handle_characters_resolve_choice(slug, display_mode, engine),
        [slug, "--random-resolve"] => handle_characters_random_resolve(slug, display_mode, engine),
        _ => Err(fail(
            "Unknown subcommand. Try `characters resolve_choice --help`.",
        )),
    }
}

fn handle_characters_resolve_choice(
    slug: &str,
    display_mode: DisplayMode,
    engine: &mut Engine,
) -> CmdResult {
    let req = Request::CharactersChoices {
        character: slug,
        display_mode: display_mode.as_str(),
    };
    let choices = call_or_report::<ChoicesResponse>(engine, &req)?.pending_choices;
    // Every pending choice is resolved by asking, so a terminal is needed
    // exactly when there's at least one. Checked after the (read-only)
    // fetch, so "nothing to resolve" still succeeds without one.
    if !choices.is_empty() {
        require_terminal(
            "characters resolve_choice",
            "; pass --random-resolve to resolve its choices randomly",
        )?;
    }

    let Some(choice) = select_pending_choice(&choices)? else {
        return Ok(());
    };

    let Some(resolution) = prompt_choice_value(choice, engine)? else {
        return Ok(());
    };

    let req = build_resolve_choice_request(slug, choice, &resolution)?;
    let c = call_or_report::<CharacterData>(engine, &req)?;
    report_table_result(&resolution, c.table_result.as_ref());
    display::print_character(&c);
    if !c.pending_choices.is_empty() {
        display::print_pending_choices(&c.pending_choices);
    }
    Ok(())
}

/// `Ok(None)` when there's nothing to choose (no pending choices) or input
/// ended at the prompt; an out-of-range selection is a failure.
pub(crate) fn select_pending_choice(
    choices: &[PendingChoice],
) -> Result<Option<&PendingChoice>, Failed> {
    if choices.is_empty() {
        println!("No pending choices to resolve.");
        return Ok(None);
    }
    if choices.len() == 1 {
        return Ok(Some(&choices[0]));
    }
    println!("Pending choices:");
    for (i, c) in choices.iter().enumerate() {
        println!("  {}: {}", i + 1, c.name);
    }
    let Some(idx) = prompt_integer("Select choice (number):") else {
        return Ok(None);
    };
    match selection_index(idx, choices.len()) {
        Some(i) => Ok(Some(&choices[i])),
        None => Err(fail("Invalid selection.")),
    }
}

/// Maps 1-based user input onto a 0-based index, rejecting anything outside
/// `1..=len` (notably `0`, which `saturating_sub` used to alias to entry 1).
fn selection_index(input: i64, len: usize) -> Option<usize> {
    if input >= 1 && (input as usize) <= len {
        Some(input as usize - 1)
    } else {
        None
    }
}

fn handle_characters_spells(slug: &str, engine: &mut Engine) -> CmdResult {
    let req = Request::CharactersSpells { character: slug };
    let r = call_or_report::<PreparationStateResponse>(engine, &req)?;
    display::print_spells(&r);
    Ok(())
}

/// `characters prepare <slug> [--class <id>] <spell_id>...`: the class to
/// prepare through (wherever `--class` appears) and the spells.
fn parse_prepare_args<'a>(args: &[&'a str]) -> Result<(Option<&'a str>, Vec<&'a str>), Failed> {
    let flags: Vec<usize> = (0..args.len()).filter(|&i| args[i] == "--class").collect();
    let (class, items): (Option<&str>, Vec<&str>) = match flags.as_slice() {
        [] => (None, args.to_vec()),
        [at] => {
            let id = args
                .get(at + 1)
                .ok_or_else(|| fail("`--class` needs a class id."))?;
            let rest = args[..*at].iter().chain(&args[at + 2..]).copied().collect();
            (Some(id), rest)
        }
        _ => return Err(fail("`--class` given more than once.")),
    };
    if items.is_empty() {
        return Err(fail(
            "Expected at least one spell. Try `characters prepare --help`.",
        ));
    }
    Ok((class, items))
}

fn handle_prepare(
    slug: &str,
    items: &[&str],
    class: Option<&str>,
    engine: &mut Engine,
) -> CmdResult {
    let req = Request::CharactersActivate {
        character: slug,
        verb: "prepare",
        items,
        class,
    };
    let r = call_or_report::<InventoryResponse>(engine, &req)?;
    display::print_inventory_response(&r);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{
        ChoiceResolution, GenArgs, PendingChoice, build_resolve_choice_request, parse_gen_args,
        parse_instantiate_args, parse_prepare_args, parse_roll_flags, selection_index,
    };

    #[test]
    fn prepare_args_take_an_optional_class_anywhere() {
        let cases: [(&[&str], Option<&str>, &[&str]); 3] = [
            (&["bless", "shield"], None, &["bless", "shield"]),
            (
                &["--class", "wizard", "shield"],
                Some("wizard"),
                &["shield"],
            ),
            (
                &["shield", "--class", "wizard"],
                Some("wizard"),
                &["shield"],
            ),
        ];
        for (args, class, items) in cases {
            assert_eq!(parse_prepare_args(args).unwrap(), (class, items.to_vec()));
        }
    }

    #[test]
    fn prepare_args_need_a_spell_and_one_class_id() {
        let bad: [&[&str]; 4] = [
            &[],
            &["--class", "wizard"],
            &["shield", "--class"],
            &["--class", "a", "--class", "b", "shield"],
        ];
        for args in bad {
            assert!(parse_prepare_args(args).is_err(), "{args:?}");
        }
    }

    #[test]
    fn roll_flags_take_a_source_in_either_order() {
        assert_eq!(
            parse_roll_flags(&["--source", "bard"]).unwrap(),
            (false, Some("bard"))
        );
        for flags in [
            ["--critical", "--source", "bard"],
            ["--source", "bard", "--critical"],
        ] {
            assert_eq!(parse_roll_flags(&flags).unwrap(), (true, Some("bard")));
        }
        assert!(parse_roll_flags(&["--source"]).is_err());
    }

    #[test]
    fn roll_flags_take_critical() {
        assert_eq!(parse_roll_flags(&[]).unwrap(), (false, None));
        assert_eq!(parse_roll_flags(&["--critical"]).unwrap(), (true, None));
        assert!(parse_roll_flags(&["--crit"]).is_err());
        assert!(parse_roll_flags(&["--critical", "extra"]).is_err());
    }
    use crate::protocol::TableAnswer;

    fn table_choice(scope: Option<(&str, &str)>) -> PendingChoice {
        PendingChoice {
            choice_type: "pending".to_string(),
            id: "bond".to_string(),
            name: "Bond".to_string(),
            count: Some(1),
            roll: None,
            options: None,
            earned_at_level: None,
            scope_type: scope.map(|(t, _)| t.to_string()),
            scope_id: scope.map(|(_, id)| id.to_string()),
            building_choice: false,
            table: Some("acolyte_bond".to_string()),
            allow_custom_text: true,
            rows: Some(vec![]),
        }
    }

    #[test]
    fn a_table_answer_goes_to_its_scope() {
        let choice = table_choice(Some(("background", "acolyte")));
        let roll = ChoiceResolution::Table(TableAnswer::Roll);
        assert!(build_resolve_choice_request("aria", &choice, &roll).is_ok());
    }

    #[test]
    fn a_table_answer_without_a_scope_is_refused() {
        // `fail` prints the message and returns a bare `Failed`.
        let choice = table_choice(None);
        let roll = ChoiceResolution::Table(TableAnswer::Roll);
        assert!(build_resolve_choice_request("aria", &choice, &roll).is_err());
    }

    fn alignment_choice() -> PendingChoice {
        PendingChoice {
            table: None,
            allow_custom_text: false,
            rows: None,
            building_choice: true,
            id: "alignment".to_string(),
            name: "Alignment".to_string(),
            ..table_choice(None)
        }
    }

    #[test]
    fn a_building_choice_is_answered_without_a_scope() {
        let pick = ChoiceResolution::Option("lawful_good".to_string());
        let choice = alignment_choice();
        let req = build_resolve_choice_request("aria", &choice, &pick).unwrap();
        assert_eq!(
            serde_json::to_value(&req).unwrap(),
            serde_json::json!({
                "command": "characters.resolve_choice",
                "character": "aria",
                "choice": "alignment",
                "selection": "lawful_good"
            })
        );
    }

    #[test]
    fn a_building_choice_refuses_a_table_answer() {
        let roll = ChoiceResolution::Table(TableAnswer::Roll);
        assert!(build_resolve_choice_request("aria", &alignment_choice(), &roll).is_err());
    }

    #[test]
    fn gen_takes_a_system_and_an_optional_save_flag_in_any_position() {
        assert_eq!(
            parse_gen_args(&["dnd_5e_srd"]),
            Ok(GenArgs {
                system: "dnd_5e_srd",
                save: false
            })
        );
        for tokens in [&["dnd_5e_srd", "--save"][..], &["--save", "dnd_5e_srd"][..]] {
            assert_eq!(
                parse_gen_args(tokens),
                Ok(GenArgs {
                    system: "dnd_5e_srd",
                    save: true
                })
            );
        }
    }

    #[test]
    fn gen_rejects_a_missing_system_unknown_flags_and_extra_arguments() {
        assert!(parse_gen_args(&[]).is_err());
        assert!(parse_gen_args(&["--save"]).is_err());
        assert!(parse_gen_args(&["dnd_5e_srd", "--force"]).is_err());
        assert!(parse_gen_args(&["dnd_5e_srd", "other"]).is_err());
    }

    #[test]
    fn instantiate_takes_a_concept_and_optional_name_and_save_flags() {
        let args = parse_instantiate_args(&["dnd_5e_srd", "creature", "wolf"]).unwrap();
        assert_eq!(
            (
                args.system,
                args.concept_type,
                args.concept_id,
                args.name,
                args.save
            ),
            ("dnd_5e_srd", "creature", "wolf", None, false)
        );

        let args = parse_instantiate_args(&[
            "dnd_5e_srd",
            "creature",
            "wolf",
            "--name",
            "Grey",
            "Fang",
            "--save",
        ])
        .unwrap();
        assert_eq!((args.name.as_deref(), args.save), (Some("Grey Fang"), true));

        let args =
            parse_instantiate_args(&["--save", "dnd_5e_srd", "creature", "wolf", "--name", "Rex"])
                .unwrap();
        assert_eq!((args.name.as_deref(), args.save), (Some("Rex"), true));
    }

    #[test]
    fn instantiate_rejects_missing_or_extra_arguments_and_bad_flags() {
        let err = |tokens: &[&str]| parse_instantiate_args(tokens).is_err();
        assert!(err(&["dnd_5e_srd", "creature"]));
        assert!(err(&["dnd_5e_srd", "creature", "wolf", "extra"]));
        assert!(err(&["dnd_5e_srd", "creature", "wolf", "--name"]));
        assert!(err(&["dnd_5e_srd", "creature", "wolf", "--name", "-Rex"]));
        assert!(err(&[
            "dnd_5e_srd",
            "creature",
            "wolf",
            "--name",
            "A",
            "--name",
            "B"
        ]));
        assert!(err(&["dnd_5e_srd", "creature", "wolf", "--fast"]));
    }

    #[test]
    fn selection_index_accepts_the_full_valid_range() {
        assert_eq!(selection_index(1, 3), Some(0));
        assert_eq!(selection_index(3, 3), Some(2));
    }

    #[test]
    fn selection_index_rejects_zero() {
        // 0 used to alias to entry 1 via saturating_sub
        assert_eq!(selection_index(0, 3), None);
    }

    #[test]
    fn selection_index_rejects_out_of_range_and_negative_input() {
        assert_eq!(selection_index(4, 3), None);
        assert_eq!(selection_index(-1, 3), None);
    }
}
