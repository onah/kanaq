//! `kanaq walk`: list the files and directories under a directory, one path
//! per line, shallowest first. Built as the listing command for fzf, piped
//! through `kanaq annotate`:
//!
//! ```sh
//! kanaq walk --dirs | kanaq annotate |
//!   fzf --delimiter '\t' --nth 2 --accept-nth 1 --color nth:dim
//! ```
//!
//! It stands in for `find` where there is none (Windows), and is quicker
//! there than walking the tree in PowerShell.
//!
//! Contract: `kanaq walk [--dirs] [--exclude <name>]... [<dir>]`. Paths are
//! printed as `<dir>` joined with the entry's relative path, in the
//! platform's separator; without `<dir>`, relative to the current directory
//! with no "./" in front. `--exclude` names entries to skip and never
//! descend into, replacing the default (.git and node_modules); give it
//! once with an empty name to skip nothing. Output is flushed every 50ms
//! so fzf can show paths during a long walk. A closed stdout (fzf exited
//! after a selection) ends the walk quietly.

use kanaq::walk::{DEFAULT_EXCLUDES, WalkOptions, walk};
use std::ffi::OsString;
use std::io::{self, BufWriter, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

const FLUSH_INTERVAL: Duration = Duration::from_millis(50);

struct Args {
    root: PathBuf,
    options: WalkOptions,
}

fn parse_args(mut args: impl Iterator<Item = String>) -> Result<Args, String> {
    let mut dirs_only = false;
    let mut excludes: Option<Vec<OsString>> = None;
    let mut root = None;

    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--dirs" => dirs_only = true,
            "--exclude" => {
                let name = args.next().ok_or("--exclude requires a value")?;
                let excludes = excludes.get_or_insert_with(Vec::new);
                if !name.is_empty() {
                    excludes.push(OsString::from(name));
                }
            }
            other if other.starts_with("--") => {
                return Err(format!("unrecognized argument: {other}"));
            }
            other if root.is_none() => root = Some(PathBuf::from(other)),
            other => return Err(format!("unexpected argument: {other}")),
        }
    }

    Ok(Args {
        root: root.unwrap_or_default(),
        options: WalkOptions {
            dirs_only,
            excludes: excludes
                .unwrap_or_else(|| DEFAULT_EXCLUDES.iter().map(OsString::from).collect()),
        },
    })
}

pub fn run(args: impl Iterator<Item = String>) -> Result<(), String> {
    let args = parse_args(args)?;

    let mut out = BufWriter::new(io::stdout().lock());
    let mut last_flush = Instant::now();
    let result = walk(&args.root, &args.options, |path| {
        write_path(&mut out, path)?;
        out.write_all(b"\n")?;
        if last_flush.elapsed() >= FLUSH_INTERVAL {
            out.flush()?;
            last_flush = Instant::now();
        }
        Ok(())
    });
    // The only errors come from writing, i.e. a reader that went away.
    if result.is_ok() {
        let _ = out.flush();
    }
    Ok(())
}

/// Write a path as its raw bytes where paths are bytes (so a name that is
/// not valid UTF-8 survives), and as UTF-8 elsewhere.
fn write_path(out: &mut impl Write, path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStrExt;
        out.write_all(path.as_os_str().as_bytes())
    }
    #[cfg(not(unix))]
    {
        out.write_all(path.to_string_lossy().as_bytes())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(args: &[&str]) -> Result<Args, String> {
        parse_args(args.iter().map(|a| a.to_string()))
    }

    #[test]
    fn defaults_walk_the_current_directory_with_default_excludes() {
        let args = parse(&[]).unwrap();
        assert_eq!(args.root, PathBuf::new());
        assert!(!args.options.dirs_only);
        assert_eq!(args.options.excludes, vec![".git", "node_modules"]);
    }

    #[test]
    fn excludes_replace_the_default_and_an_empty_one_means_none() {
        let args = parse(&["--exclude", "target", "--exclude", "dist"]).unwrap();
        assert_eq!(args.options.excludes, vec!["target", "dist"]);
        assert!(
            parse(&["--exclude", ""])
                .unwrap()
                .options
                .excludes
                .is_empty()
        );
    }

    #[test]
    fn takes_dirs_and_one_root() {
        let args = parse(&["--dirs", "src"]).unwrap();
        assert!(args.options.dirs_only);
        assert_eq!(args.root, PathBuf::from("src"));
        assert!(parse(&["a", "b"]).is_err());
        assert!(parse(&["--bogus"]).is_err());
        assert!(parse(&["--exclude"]).is_err());
    }
}
