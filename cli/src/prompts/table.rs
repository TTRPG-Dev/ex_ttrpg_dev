//! The prompt for a choice that rolls on a table: roll, pick a row, or
//! write your own.

use super::{prompt_loop, prompt_nonempty_string};
use crate::protocol::{PendingChoice, TableAnswer, TableRow};

/// What the player typed at a table prompt. Writing their own text asks a
/// second question, so it's a step of its own.
#[derive(Debug, PartialEq)]
enum TableInput {
    Roll,
    Pick(i64),
    Write,
}

fn parse_table_input(
    trimmed: &str,
    rows: &[TableRow],
    allow_custom_text: bool,
) -> Result<TableInput, String> {
    match trimmed {
        "r" | "roll" => return Ok(TableInput::Roll),
        "w" | "write" if allow_custom_text => return Ok(TableInput::Write),
        _ => {}
    }
    trimmed
        .parse::<i64>()
        .ok()
        .filter(|n| rows.iter().any(|row| row.roll == *n))
        .map(TableInput::Pick)
        .ok_or_else(|| format!("Enter {}.", table_prompt_choices(rows, allow_custom_text)))
}

fn table_prompt_choices(rows: &[TableRow], allow_custom_text: bool) -> String {
    let pick = match (rows.first(), rows.last()) {
        (Some(first), Some(last)) => format!(", a number ({}-{}) to pick", first.roll, last.roll),
        _ => String::new(),
    };
    let write = if allow_custom_text {
        ", or 'w' to write your own"
    } else {
        ""
    };
    format!("'r' to roll{pick}{write}")
}

/// Lists a table choice's rows by the roll that lands on each, then asks
/// to roll, pick a row, or (when it allows custom text) write their own.
pub(crate) fn prompt_table_answer(choice: &PendingChoice) -> Option<TableAnswer> {
    let rows = choice.rows.as_deref().unwrap_or_default();
    let allow = choice.allow_custom_text;
    println!();
    let width = rows
        .iter()
        .map(|row| row.roll.to_string().len())
        .max()
        .unwrap_or(1);
    for row in rows {
        println!("  {:>width$}. {}", row.roll, row.label);
    }
    let question = format!("{}: {}: ", choice.name, table_prompt_choices(rows, allow));
    let input = prompt_loop(&question, |line| {
        parse_table_input(line.trim().to_lowercase().as_str(), rows, allow)
    })?;
    match input {
        TableInput::Roll => Some(TableAnswer::Roll),
        TableInput::Pick(roll) => Some(TableAnswer::Pick(roll)),
        TableInput::Write => {
            prompt_nonempty_string(&format!("Your {}:", choice.name)).map(TableAnswer::Text)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rows() -> Vec<TableRow> {
        (1..=4)
            .map(|roll| TableRow {
                roll,
                label: format!("entry {roll}"),
            })
            .collect()
    }

    #[test]
    fn table_input_rolls_picks_a_listed_roll_or_writes() {
        assert_eq!(parse_table_input("r", &rows(), false), Ok(TableInput::Roll));
        assert_eq!(
            parse_table_input("roll", &rows(), false),
            Ok(TableInput::Roll)
        );
        assert_eq!(
            parse_table_input("3", &rows(), false),
            Ok(TableInput::Pick(3))
        );
        assert_eq!(parse_table_input("w", &rows(), true), Ok(TableInput::Write));
    }

    #[test]
    fn table_input_refuses_unlisted_rolls_and_writing_when_not_allowed() {
        assert!(parse_table_input("0", &rows(), true).is_err());
        assert!(parse_table_input("5", &rows(), true).is_err());
        assert_eq!(
            parse_table_input("w", &rows(), false),
            Err("Enter 'r' to roll, a number (1-4) to pick.".to_string())
        );
    }
}
