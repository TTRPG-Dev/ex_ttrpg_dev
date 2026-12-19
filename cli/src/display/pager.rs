//! Piping long content through the system pager.

pub(crate) fn page_output(content: &str) {
    use std::io::{IsTerminal, Write};
    use std::process::{Command, Stdio};

    // Paging is for a person reading a terminal. Piped or redirected (a
    // one-shot command in a script), the output is printed as is: a pager
    // there would at best pass it through, and at worst wait for input.
    if !std::io::stdout().is_terminal() {
        print!("{content}");
        return;
    }

    let terminal_height = crossterm::terminal::size()
        .map(|(_, h)| h as usize)
        .unwrap_or(24);
    if content.lines().count() <= terminal_height {
        print!("{content}");
        return;
    }

    let pager = std::env::var("PAGER").unwrap_or_else(|_| "less".to_string());
    let mut pager_parts = pager.split_whitespace();
    let Some(program) = pager_parts.next() else {
        print!("{content}");
        return;
    };

    if let Ok(mut child) = Command::new(program)
        .args(pager_parts)
        .stdin(Stdio::piped())
        .spawn()
    {
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(content.as_bytes());
        }
        let _ = child.wait();
    } else {
        print!("{content}");
    }
}
