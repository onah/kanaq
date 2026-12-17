//! Core logic for `kanaq walk`: list the paths under a directory, shallowest
//! first, for fzf to show while the walk is still going.
//!
//! `commands/walk.rs` is the CLI wrapper that writes the paths out.

use std::collections::VecDeque;
use std::ffi::OsString;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// Directory names skipped when the caller names none.
pub const DEFAULT_EXCLUDES: [&str; 2] = [".git", "node_modules"];

pub struct WalkOptions {
    /// List directories only (as fzf's Alt-C wants), not files.
    pub dirs_only: bool,
    /// Entry names skipped, and never descended into when they are
    /// directories (like `find -prune`).
    pub excludes: Vec<OsString>,
}

/// Walk `root` breadth first, calling `emit` with each path as `root` joined
/// with the entry's relative path (so a `root` of "" gives paths relative to
/// the current directory, with no "./" in front). Entries within a
/// directory come in name order.
///
/// Symbolic links (and, on Windows, junctions) are listed but never
/// descended into, so a link back up the tree cannot loop. Directories that
/// cannot be read are skipped. Stops at, and returns, the first error from
/// `emit` (e.g. fzf closed the pipe).
pub fn walk(
    root: &Path,
    options: &WalkOptions,
    mut emit: impl FnMut(&Path) -> io::Result<()>,
) -> io::Result<()> {
    let mut queue = VecDeque::from([root.to_path_buf()]);
    while let Some(dir) = queue.pop_front() {
        let read_from = if dir.as_os_str().is_empty() {
            Path::new(".")
        } else {
            dir.as_path()
        };
        let Ok(read_dir) = fs::read_dir(read_from) else {
            continue;
        };
        let mut entries: Vec<(PathBuf, bool, bool)> = read_dir
            .filter_map(Result::ok)
            .filter(|entry| !options.excludes.contains(&entry.file_name()))
            .filter_map(|entry| {
                let file_type = entry.file_type().ok()?;
                let path = dir.join(entry.file_name());
                let descend = file_type.is_dir();
                // A link counts as a directory if it points at one.
                let is_dir = descend
                    || (file_type.is_symlink() && fs::metadata(&path).is_ok_and(|m| m.is_dir()));
                Some((path, is_dir, descend))
            })
            .collect();
        entries.sort_by(|a, b| a.0.cmp(&b.0));

        for (path, is_dir, descend) in entries {
            if is_dir || !options.dirs_only {
                emit(&path)?;
            }
            if descend {
                queue.push_back(path);
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(name: &str) -> Self {
            let path =
                std::env::temp_dir().join(format!("kanaq-walk-test-{}-{name}", std::process::id()));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).unwrap();
            Self(path)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn fixture(name: &str) -> TempDir {
        let dir = TempDir::new(name);
        for sub in ["b/deep", "a", ".git/refs", "node_modules/x"] {
            fs::create_dir_all(dir.0.join(sub)).unwrap();
        }
        for file in ["z.txt", "b/deep/f.txt", ".git/HEAD", ".hidden"] {
            fs::write(dir.0.join(file), "").unwrap();
        }
        dir
    }

    fn options(dirs_only: bool) -> WalkOptions {
        WalkOptions {
            dirs_only,
            excludes: DEFAULT_EXCLUDES.iter().map(OsString::from).collect(),
        }
    }

    fn collect(root: &Path, options: &WalkOptions) -> Vec<String> {
        let mut paths = Vec::new();
        walk(root, options, |path| {
            let relative = path.strip_prefix(root).unwrap();
            paths.push(relative.to_string_lossy().replace('\\', "/"));
            Ok(())
        })
        .unwrap();
        paths
    }

    #[test]
    fn lists_shallowest_first_in_name_order_skipping_excludes() {
        let dir = fixture("all");
        assert_eq!(
            collect(&dir.0, &options(false)),
            vec![".hidden", "a", "b", "z.txt", "b/deep", "b/deep/f.txt"]
        );
    }

    #[test]
    fn dirs_only_leaves_files_out() {
        let dir = fixture("dirs");
        assert_eq!(collect(&dir.0, &options(true)), vec!["a", "b", "b/deep"]);
    }

    #[test]
    fn excludes_can_be_replaced() {
        let dir = fixture("excludes");
        let options = WalkOptions {
            dirs_only: true,
            excludes: vec![OsString::from("b")],
        };
        assert_eq!(
            collect(&dir.0, &options),
            vec![".git", "a", "node_modules", ".git/refs", "node_modules/x"]
        );
    }

    #[cfg(unix)]
    #[test]
    fn links_are_listed_but_not_followed() {
        let dir = fixture("links");
        std::os::unix::fs::symlink(&dir.0, dir.0.join("a/up")).unwrap();
        assert_eq!(
            collect(&dir.0, &options(true)),
            vec!["a", "b", "a/up", "b/deep"]
        );
    }

    #[test]
    fn an_emit_error_stops_the_walk() {
        let dir = fixture("stop");
        let mut seen = 0;
        let result = walk(&dir.0, &options(false), |_| {
            seen += 1;
            Err(io::Error::from(io::ErrorKind::BrokenPipe))
        });
        assert!(result.is_err());
        assert_eq!(seen, 1);
    }

    #[test]
    fn an_empty_root_walks_the_current_directory_without_a_prefix() {
        // Only checks the prefix: the current directory is the crate root,
        // whose contents this test does not control.
        let mut first = None;
        let _ = walk(Path::new(""), &options(false), |path| {
            first = Some(path.to_path_buf());
            Err(io::Error::from(io::ErrorKind::Interrupted))
        });
        let first = first.expect("the crate root is not empty");
        assert_eq!(first.components().count(), 1);
        assert!(!first.starts_with("."));
    }
}
