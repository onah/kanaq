//! `kanaq annotate`: reads candidate lines from stdin and writes each one
//! back with its romaji reading as a second, tab-separated column, so fzf's
//! own matcher can search Japanese text by romaji while the list is still
//! streaming in:
//!
//! ```sh
//! find . -type d | kanaq annotate |
//!   fzf --delimiter '\t' --nth 2 --accept-nth 1 --color nth:dim
//! ```
//!
//! fzf searches only the reading (`--nth 2`), prints only the original
//! (`--accept-nth 1`), and shows the reading dimmed.
//!
//! Contract: `kanaq annotate [--dict <path>]`. Each input line is passed
//! through byte for byte (a trailing CR is dropped), so paths that are not
//! valid UTF-8 survive the round trip; only the reading is computed from a
//! lossy decoding. Output is flushed whenever the input runs dry, so fzf
//! shows candidates as soon as they are listed. A closed stdout (fzf exited
//! after a selection) ends the command quietly.

use kanaq::annotate::reading;
use migemo_core::{MigemoSearcher, load_dictionary};
use std::io::{self, BufRead, BufWriter, Write};
use std::path::PathBuf;
use std::sync::mpsc;
use std::thread;

fn parse_args(mut args: impl Iterator<Item = String>) -> Result<Option<PathBuf>, String> {
    let mut dict_path = None;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--dict" => {
                dict_path = Some(PathBuf::from(args.next().ok_or("--dict requires a value")?))
            }
            other => return Err(format!("unrecognized argument: {other}")),
        }
    }
    Ok(dict_path)
}

pub fn run(args: impl Iterator<Item = String>) -> Result<(), String> {
    let dict_path = parse_args(args)?;

    // Read stdin on its own thread so the writer can tell when the input has
    // run dry (the channel is empty) and flush only then: one write per
    // burst of lines instead of one per line, without holding lines back
    // while a slow directory walk is still producing them.
    let (sender, receiver) = mpsc::channel::<Vec<u8>>();
    thread::spawn(move || {
        let mut stdin = io::stdin().lock();
        loop {
            let mut line = Vec::new();
            match stdin.read_until(b'\n', &mut line) {
                Ok(0) | Err(_) => break,
                Ok(_) => {
                    if sender.send(line).is_err() {
                        break;
                    }
                }
            }
        }
    });

    let searcher = MigemoSearcher::new(load_dictionary(dict_path.as_deref()));
    let mut out = BufWriter::new(io::stdout().lock());
    while let Ok(line) = receiver.recv() {
        if write_line(&mut out, &searcher, &line).is_err() {
            return Ok(());
        }
        for line in receiver.try_iter() {
            if write_line(&mut out, &searcher, &line).is_err() {
                return Ok(());
            }
        }
        if out.flush().is_err() {
            return Ok(());
        }
    }
    let _ = out.flush();
    Ok(())
}

fn write_line(out: &mut impl Write, searcher: &MigemoSearcher, line: &[u8]) -> io::Result<()> {
    let line = trim_line_ending(line);
    out.write_all(line)?;
    out.write_all(b"\t")?;
    out.write_all(reading(searcher, &String::from_utf8_lossy(line)).as_bytes())?;
    out.write_all(b"\n")
}

fn trim_line_ending(line: &[u8]) -> &[u8] {
    let line = line.strip_suffix(b"\n").unwrap_or(line);
    line.strip_suffix(b"\r").unwrap_or(line)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(args: &[&str]) -> Result<Option<PathBuf>, String> {
        parse_args(args.iter().map(|a| a.to_string()))
    }

    #[test]
    fn parses_optional_dictionary_path() {
        assert_eq!(parse(&[]), Ok(None));
        assert_eq!(
            parse(&["--dict", "/tmp/dict"]),
            Ok(Some(PathBuf::from("/tmp/dict")))
        );
        assert!(parse(&["--dict"]).is_err());
        assert!(parse(&["--bogus"]).is_err());
    }

    #[test]
    fn line_endings_are_trimmed_for_lf_and_crlf() {
        assert_eq!(trim_line_ending(b"a\n"), b"a");
        assert_eq!(trim_line_ending(b"a\r\n"), b"a");
        assert_eq!(trim_line_ending(b"a"), b"a");
    }

    #[test]
    fn invalid_utf8_is_passed_through_unchanged() {
        let searcher = MigemoSearcher::new(migemo_core::SkkDictionary::from_bytes(b""));
        let mut out = Vec::new();
        write_line(&mut out, &searcher, b"a\xffb\n").unwrap();
        assert!(out.starts_with(b"a\xffb\t"));
        assert!(out.ends_with(b"\n"));
    }
}
